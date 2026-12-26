#!/bin/bash
# Double-clic sur le MacBook : construit Polyglotte, l'installe sur l'iPhone (ou l'iPad) et l'ouvre.
# Se relance sans risque ; à refaire quand la signature expire (un an au plus) ou quand l'app change.
#   ESSAI=1 : construit pour iPhone sans signer ni installer (vérification sans appareil).
# Même patron que les autres apps du MacBook (Atlas, Cave). Le dossier est préparé depuis le DGX
# par `ios/outils/synchro.sh` : ce fichier ne télécharge rien et n'engendre pas le projet Xcode.
cd "$(dirname "$0")" || exit 1
JOURNAL=journaux/installation.log
mkdir -p journaux build && : >"$JOURNAL"

dire() { printf '\n%s\n' "$*"; }
fin() { [ -t 0 ] && read -r -p "Appuie sur Entrée pour fermer. " _; exit "$1"; }
arret() { dire "ARRÊT : $*"; dire "Détail : $PWD/$JOURNAL"; fin 1; }
attendre() { dire "$*"; read -r -p "Puis appuie sur Entrée ici. " _ || exit 1; }

# (`ls` échoue dès qu'un des deux motifs ne trouve rien : on juge sur ce qu'il affiche.)
[ -n "$(ls -d /Applications/Xcode-2[7-9]*.app /Applications/Xcode-[3-9][0-9]*.app 2>/dev/null)" ] ||
  arret "Xcode 27 est introuvable dans Applications."
. outils/environnement.sh
ESPACE=app/ios/Polyglotte.xcworkspace
[ -d "$ESPACE" ] && [ -d app/node_modules ] ||
  arret "le dossier est incomplet : demande à Claude de relancer la synchronisation (ios/outils/synchro.sh)."
construire() {
  nice -n 10 xcodebuild build -workspace "$ESPACE" -scheme Polyglotte -configuration Release \
    -derivedDataPath build/iphone "$@" >>"$JOURNAL" 2>&1
}

occuper; trap liberer EXIT
if [ -n "$ESSAI" ]; then
  dire "Essai : construction pour iPhone, sans signature…"
  construire -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO || arret "la construction a échoué."
  dire "Construction réussie. Rien n'a été signé ni installé."
  exit 0
fi

# L'équipe de signature : celle déjà choisie pour Polyglotte, sinon celle d'Atlas (même compte
# Apple). Elle reste sur le MacBook, dans Local.xcconfig ; le projet Xcode engendré n'en porte pas.
if ! grep -qE '^DEVELOPMENT_TEAM = [A-Z0-9]{10}$' Local.xcconfig 2>/dev/null; then
  grep -hE '^DEVELOPMENT_TEAM = [A-Z0-9]{10}$' ../atlas-ios/Local.xcconfig 2>/dev/null | head -1 >Local.xcconfig
  [ -s Local.xcconfig ] || arret "l'équipe de signature est introuvable : installe d'abord Atlas, puis relance ce fichier."
fi
EQUIPE=$(sed -n 's/^DEVELOPMENT_TEAM = //p' Local.xcconfig | head -1)

# L'appareil : par câble de préférence, sinon par le Wi-Fi s'il est déjà lié à ce Mac.
appareil() {
  xcrun devicectl list devices -q -j build/appareils.json >>"$JOURNAL" 2>&1
  python3 -I - build/appareils.json <<'P'
import json, sys
try: tous = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: tous = []
rang = {"wired": 0, "localNetwork": 1}
bons = []
for a in tous:
    h, c = a.get("hardwareProperties", {}), a.get("connectionProperties", {})
    if h.get("deviceType") in ("iPhone", "iPad") and h.get("reality") != "simulated" and c.get("transportType") in rang:
        bons.append((rang[c["transportType"]], h["deviceType"] != "iPhone", a["identifier"], h.get("udid", ""),
                     c.get("pairingState", "?"), a.get("deviceProperties", {}).get("name", "?")))
if bons: print("\t".join(sorted(bons)[0][2:]))
P
}
lire() { IFS=$'\t' read -r ID UDID LIE NOM <<<"$(appareil)"; }
lire
until [ -n "$ID" ]; do
  attendre "iPhone introuvable. Branche-le en USB, déverrouille-le, touche « Se fier » s'il le demande.
(Pour abandonner, ferme cette fenêtre.)"
  lire
done
if [ "$LIE" != paired ]; then
  dire "Garde l'appareil déverrouillé et touche « Se fier »…"
  xcrun devicectl manage pair --device "$ID" >>"$JOURNAL" 2>&1
fi

dire "Construction et signature pour « $NOM » (quelques minutes)."
echo "Si le Mac demande ton mot de passe pour « codesign » : tape celui de ta session, puis « Toujours autoriser »."
if ! construire -destination "id=$UDID" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$EQUIPE" CODE_SIGN_STYLE=Automatic; then
  if grep -qi "PLA Update available" "$JOURNAL"; then
    open "https://developer.apple.com/account"
    arret "Apple attend que tu acceptes sa nouvelle licence de développeur : la page vient de s'ouvrir. Accepte, puis relance."
  fi
  grep -E "error: " "$JOURNAL" | grep -vE '^ *[0-9]+ \|' | sort -u | head -5
  grep -qi "Developer Mode" "$JOURNAL" && arret "active le mode développeur : Réglages, Confidentialité et sécurité, Mode développeur. Puis relance."
  grep -qiE "no account|No Accounts" "$JOURNAL" && arret "ton compte Apple n'est pas vu : Xcode, Settings, Apple Accounts."
  # Le trousseau ne signe que dans la session ouverte à l'écran : lancé à distance (ssh), ce
  # fichier construit tout puis échoue ici, sur la première signature (#142).
  grep -qE "errSecInternalComponent|User interaction is not allowed" "$JOURNAL" &&
    arret "le Mac n'a pas pu signer. Lance ce fichier par un double-clic dans le Finder (pas à distance) ; s'il demande ton mot de passe pour « codesign », tape-le puis « Toujours autoriser »."
  arret "la construction a échoué. Copie les lignes ci-dessus à Claude."
fi

dire "Installation sur « $NOM »…"
PRODUIT=build/iphone/Build/Products/Release-iphoneos/Polyglotte.app
xcrun devicectl device install app --device "$ID" "$PRODUIT" >>"$JOURNAL" 2>&1 || arret "l'installation a échoué. Appareil déverrouillé ?"
xcrun devicectl device process launch --device "$ID" "$IDENTIFIANT" >>"$JOURNAL" 2>&1 ||
  { dire "Polyglotte est installée : touche son icône."; fin 0; }
dire "C'est fait. Polyglotte s'ouvre sur « $NOM »."
fin 0

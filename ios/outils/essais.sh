#!/bin/bash
# Sur le MacBook : réinstalle l'app compilée sur un simulateur dédié, joue les essais d'écran et
# range les images dans images/<appareil>/. Aucune fenêtre ne s'ouvre.
#   outils/essais.sh [iphone|ipad] [nom du test…]      REPETITIONS=3 pour rejouer chaque test
#   PHRASE=fichier.wav : joue ce fichier par les haut-parleurs du Mac à chaque ouverture du
#   micro. Le micro du simulateur est celui du Mac : l'app entend la phrase (test5MicroEntend).
#   GAIN=2 la joue deux fois plus fort, sans toucher au volume du Mac. MOT=… : un mot qui
#   doit apparaître dans ce que l'app a entendu.
#   Un passage avec PHRASE tourne sur une copie jetable du simulateur (voir plus bas).
# Le Mac est réveillé et tenu éveillé le temps des essais : assoupi, son audio est à l'arrêt
# et le micro du simulateur fait planter l'app (voir outils/environnement.sh).
# Un seul simulateur à la fois, éteint à la sortie : deux démarrages ensemble ont porté la charge
# du MacBook à 519 (25/12/2026). Ne jamais démarrer un simulateur à la main, passer par ici.
# L'app est désinstallée d'abord : chaque passage part de réglages et de carnets vierges. Elle
# parle au vrai serveur du projet (préréglé), joignable depuis le MacBook par Tailscale.
cd "$(dirname "$0")/.." || exit 1
. outils/environnement.sh
APPAREIL=${1:-iphone}
case "$APPAREIL" in
  iphone) FICHIER=.sim; MODELE="iPhone 17" ;;
  ipad) FICHIER=.sim-ipad; MODELE="iPad (A16)" ;;
  *) echo "ARRÊT : appareil inconnu « $APPAREIL » (iphone ou ipad)."; exit 1 ;;
esac
APP=app/build/Polyglotte.app
[ -d "$APP" ] || { echo "ARRÊT : pas d'app compilée (outils/construire.sh)."; exit 1; }
[ -d PolyglotteEssais.xcodeproj ] || { echo "ARRÊT : pas de projet d'essais (outils/preparer.sh)."; exit 1; }
[ -s "$FICHIER" ] || xcrun simctl create "Polyglotte-$APPAREIL" "$MODELE" >"$FICHIER"
SIM=$(cat "$FICHIER"); R=build/essais-$APPAREIL.xcresult; IMAGES=images/$APPAREIL
CHOIX=(); for t in "${@:2}"; do CHOIX+=("-only-testing:Essais/EssaisEcran/$t"); done
rm -rf "$R" "$IMAGES"; mkdir -p build journaux
[ -z "$PHRASE" ] || [ -f "$PHRASE" ] || { echo "ARRÊT : phrase introuvable ($PHRASE)."; exit 1; }
occuper
eveiller || echo "ATTENTION : $AUDIO_BLOQUE. Les essais qui ouvrent le micro vont planter."
for autre in .sim .sim-ipad; do
  [ "$autre" != "$FICHIER" ] && [ -s "$autre" ] && xcrun simctl shutdown "$(cat "$autre")" 2>/dev/null
done
GUET=
JETABLE=
eteindre() {
  [ -n "$GUET" ] && { pkill -P "$GUET"; kill "$GUET"; wait "$GUET"; } 2>/dev/null
  xcrun simctl shutdown "$SIM" 2>/dev/null
  [ -n "$JETABLE" ] && xcrun simctl delete "$SIM" 2>/dev/null
  liberer
}
trap eteindre EXIT
# Une phrase reconnue abîme le simulateur. Tant que le modèle de reconnaissance « sur
# l'appareil » de la langue apprise manque, la parole est reconnue par les serveurs d'Apple.
# À la première phrase reconnue, iOS s'abonne à ce modèle et le télécharge (337 Mo pour le
# catalan, en quelques secondes, puis à chaque allumage). Or c'est une image disque qu'un
# simulateur ne sait pas monter : toute écoute échoue ensuite, l'app affiche « Le micro est
# indisponible » et journaux/reco-<appareil>.log montre « failed to parse json file …/mini.json ».
# Donc : un passage où quelqu'un parle (PHRASE) tourne sur une copie jetable du simulateur,
# supprimée à la sortie ; et un simulateur qui a déjà ce modèle est remis à neuf.
xcrun simctl shutdown "$SIM" 2>/dev/null
for modele in "$HOME/Library/Developer/CoreSimulator/Devices/$SIM"/data/private/var/MobileAsset/AssetsV2/com_apple_MobileAsset_UAF_Siri_Understanding/purpose_auto/*.asset; do
  [ -f "$modele/Info.plist" ] || continue
  nom=$(/usr/libexec/PlistBuddy -c 'Print :MobileAssetProperties:AssetSpecifier' "$modele/Info.plist" 2>/dev/null)
  case "$nom" in
    com.apple.siri.asr.assistant.fr_FR|com.apple.siri.asr.assistant.en_US) ;; # langues du simulateur
    com.apple.siri.asr.assistant.*)
      echo "Ce simulateur a déjà reconnu une phrase (modèle ${nom##*.}) : il est remis à neuf."
      xcrun simctl erase "$SIM"; break ;;
  esac
done
if [ -n "$PHRASE" ]; then
  xcrun simctl delete "Polyglotte-$APPAREIL-voix" 2>/dev/null # reste d'un passage interrompu
  SIM=$(xcrun simctl clone "$SIM" "Polyglotte-$APPAREIL-voix") && JETABLE=1 ||
    { echo "ARRÊT : la copie du simulateur a échoué."; exit 1; }
fi
xcrun simctl boot "$SIM" 2>/dev/null; xcrun simctl bootstatus "$SIM" >/dev/null
xcrun simctl uninstall "$SIM" "$IDENTIFIANT" 2>/dev/null
xcrun simctl install "$SIM" "$APP" || { echo "ARRÊT : l'installation sur le simulateur a échoué."; exit 1; }
# Le guetteur de la phrase : le micro intégré du MacBook s'annonce par « Digital Mic … 'goin' »
# dans le journal du service audio quand un programme l'ouvre.
if [ -n "$PHRASE" ]; then
  ( log stream --style compact --predicate \
      'process == "coreaudiod" AND eventMessage CONTAINS "Digital Mic" AND eventMessage CONTAINS "goin"' 2>/dev/null |
      while read -r ligne; do
        case "$ligne" in [0-9][0-9][0-9][0-9]-*)
          echo "micro du Mac ouvert à $(date +%T)"
          sleep 0.7 # l'écoute s'ouvre un peu après le micro
          afplay -v "${GAIN:-1}" "$PHRASE" && echo "  phrase jouée, finie à $(date +%T)" ||
            echo "  la phrase n'a pas pu être jouée" ;;
        esac
      done ) >"journaux/phrase-$APPAREIL.log" 2>&1 &
  GUET=$!
fi
env ${PHRASE:+TEST_RUNNER_PHRASE=1} ${MOT:+TEST_RUNNER_MOT="$MOT"} \
xcodebuild test -project PolyglotteEssais.xcodeproj -scheme Essais -destination "id=$SIM" \
  -derivedDataPath build/essais -collect-test-diagnostics never -resultBundlePath "$R" \
  "${CHOIX[@]}" ${REPETITIONS:+-test-iterations "$REPETITIONS"} >"journaux/essais-$APPAREIL.log" 2>&1; CODE=$?
grep -E "Test Case|error:|\*\* TEST|ESSAI · " "journaux/essais-$APPAREIL.log" | awk '!vu[$0]++'
[ -n "$PHRASE" ] && cat "journaux/phrase-$APPAREIL.log"
# Ce que l'app et le système audio ont consigné pendant les essais : c'est là que se lit un
# plantage ou un micro qui ne s'ouvre pas. Le simulateur doit encore tourner pour le rendre.
xcrun simctl spawn "$SIM" log show --last 15m --style compact --info --debug \
  --predicate 'process == "Polyglotte"' >"journaux/app-$APPAREIL.log" 2>/dev/null
# La reconnaissance vocale tourne dans d'autres processus que l'app : leurs erreurs sont là.
xcrun simctl spawn "$SIM" log show --last 5m --style compact --info --debug --predicate \
  'process != "Polyglotte" AND (subsystem BEGINSWITH "com.apple.speech" OR subsystem BEGINSWITH "com.apple.siri" OR eventMessage CONTAINS "ErrorDomain")' \
  >"journaux/reco-$APPAREIL.log" 2>/dev/null
xcrun xcresulttool export attachments --path "$R" --output-path "$IMAGES" >/dev/null &&
python3 -I - "$IMAGES" <<'P'
import json, os, sys
d = sys.argv[1]
for t in json.load(open(d + "/manifest.json")):
    for a in t["attachments"]:
        n = a["suggestedHumanReadableName"]
        if n[0].isdigit(): os.rename(d + "/" + a["exportedFileName"], d + "/" + n.split("_0_")[0] + ".png")
        else: os.remove(d + "/" + a["exportedFileName"])
P
ls "$IMAGES"; exit $CODE

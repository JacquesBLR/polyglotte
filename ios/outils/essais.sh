#!/bin/bash
# Sur le MacBook : réinstalle l'app compilée sur un simulateur dédié, joue les essais d'écran et
# range les images dans images/<appareil>/. Aucune fenêtre ne s'ouvre.
#   outils/essais.sh [iphone|ipad] [nom du test…]      REPETITIONS=3 pour rejouer chaque test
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
occuper
for autre in .sim .sim-ipad; do
  [ "$autre" != "$FICHIER" ] && [ -s "$autre" ] && xcrun simctl shutdown "$(cat "$autre")" 2>/dev/null
done
trap 'xcrun simctl shutdown "$SIM" 2>/dev/null; liberer' EXIT
xcrun simctl boot "$SIM" 2>/dev/null; xcrun simctl bootstatus "$SIM" >/dev/null
xcrun simctl uninstall "$SIM" "$IDENTIFIANT" 2>/dev/null
xcrun simctl install "$SIM" "$APP" || { echo "ARRÊT : l'installation sur le simulateur a échoué."; exit 1; }
xcodebuild test -project PolyglotteEssais.xcodeproj -scheme Essais -destination "id=$SIM" \
  -derivedDataPath build/essais -collect-test-diagnostics never -resultBundlePath "$R" \
  "${CHOIX[@]}" ${REPETITIONS:+-test-iterations "$REPETITIONS"} >"journaux/essais-$APPAREIL.log" 2>&1; CODE=$?
grep -E "Test Case|error:|\*\* TEST|ESSAI · " "journaux/essais-$APPAREIL.log" | awk '!vu[$0]++'
# Ce que l'app et le système audio ont consigné pendant les essais : c'est là que se lit un
# plantage ou un micro qui ne s'ouvre pas. Le simulateur doit encore tourner pour le rendre.
xcrun simctl spawn "$SIM" log show --last 15m --style compact --info --debug \
  --predicate 'process == "Polyglotte"' >"journaux/app-$APPAREIL.log" 2>/dev/null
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

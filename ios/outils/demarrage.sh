#!/usr/bin/env bash
# Contrôle de démarrage, pour la CI (`ios-simulateur.yml`, runner macOS de GitHub) : installe
# et lance l'app compilée sur un iPhone et un iPad simulés, capture l'écran et vérifie que le
# processus est toujours en vie (#134). Sur le MacBook, préférer `essais.sh`, qui rejoue une
# vraie séance.
#
#   ios/outils/demarrage.sh <dossier du .app> <dossier de sortie>
#
# Échoue si l'app ne s'installe pas, ne se lance pas ou meurt au démarrage. Les captures
# et le journal de l'app sont écrits dans tous les cas : c'est ce qu'on vient lire.

set -euo pipefail

DOSSIER_APP="${1:?dossier contenant le .app}"
SORTIE="${2:?dossier de sortie}"
BUNDLE="com.jacquesblr.polyglotte"

APP="$(find "$DOSSIER_APP" -maxdepth 2 -name '*.app' -type d | head -1)"
[ -n "$APP" ] || { echo "::error::Aucun .app dans $DOSSIER_APP"; exit 1; }
PROCESSUS="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
mkdir -p "$SORTIE"
echo "App : $APP (exécutable $PROCESSUS)"

# UDID de l'appareil simulé du nom donné, dans le runtime iOS le plus récent ; à défaut,
# le premier appareil de la famille (« iPhone », « iPad »).
choisit() {
  local nom="$1" famille="$2"
  xcrun simctl list devices available -j | jq -r --arg nom "$nom" --arg famille "$famille" '
    [ .devices | to_entries[] | select(.key | test("iOS")) | .key as $rt
      | .value[] | { udid, name, rt: $rt } ] | sort_by(.rt) | reverse
    | ( map(select(.name == $nom)) + map(select(.name | startswith($famille))) )
    | first | "\(.udid)\t\(.name)\t\(.rt | sub(".*SimRuntime\\."; ""))"'
}

echecs=0

essaie() {
  local etiquette="$1" nom="$2" famille="$3"
  local udid modele runtime pid
  IFS=$'\t' read -r udid modele runtime < <(choisit "$nom" "$famille")
  [ -n "${udid:-}" ] && [ "$udid" != "null" ] || { echo "::error::Aucun $famille simulé disponible"; echecs=$((echecs + 1)); return; }
  echo "::group::$etiquette — $modele ($runtime)"

  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$APP"

  # `launch` affiche « <bundle>: <pid> » ; le processus tourne sur l'hôte, d'où `kill -0`.
  pid="$(xcrun simctl launch "$udid" "$BUNDLE" | awk -F': ' '{print $2}')"
  echo "Lancée, pid $pid"

  sleep 12
  xcrun simctl io "$udid" screenshot "$SORTIE/$etiquette-1-demarrage.png" >/dev/null 2>&1 || true
  sleep 18
  xcrun simctl io "$udid" screenshot "$SORTIE/$etiquette-2-accueil.png" >/dev/null 2>&1 || true

  xcrun simctl spawn "$udid" log show --last 2m --style compact \
    --predicate "process == \"$PROCESSUS\"" > "$SORTIE/$etiquette.log" 2>/dev/null || true

  if kill -0 "$pid" 2>/dev/null; then
    echo "✅ $modele : l'app tourne toujours après 30 s"
  else
    echo "::error::$modele : l'app est morte au démarrage (voir $etiquette.log)"
    echecs=$((echecs + 1))
  fi

  xcrun simctl shutdown "$udid" || true
  echo "::endgroup::"
}

essaie iphone "iPhone 17" "iPhone"
essaie ipad "iPad (A16)" "iPad"

# Rapports de plantage éventuels (un démarrage raté en laisse un).
find ~/Library/Logs/DiagnosticReports -name "$PROCESSUS*" -newer "$APP/Info.plist" \
  -exec cp {} "$SORTIE/" \; 2>/dev/null || true

ls -la "$SORTIE"
exit "$echecs"

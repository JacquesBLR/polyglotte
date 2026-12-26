# À sourcer par les outils qui tournent sur le MacBook. Xcode : le plus récent à partir du 27,
# comme les autres apps du MacBook (Atlas, Cave) ; `xcode-select` y pointe un Xcode 26 sans
# simulateur. Homebrew porte node et CocoaPods ; CocoaPods exige un terminal en UTF-8.
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export LANG=en_US.UTF-8
XCODE=$(ls -d /Applications/Xcode-2[7-9]*.app /Applications/Xcode-[3-9][0-9]*.app 2>/dev/null | tail -1)
export DEVELOPER_DIR=${DEVELOPER_DIR:-$XCODE/Contents/Developer}
[ -d "$DEVELOPER_DIR" ] || { echo "ARRÊT : Xcode 27 est introuvable dans Applications."; exit 1; }
IDENTIFIANT=com.jacquesblr.polyglotte

# Le MacBook porte aussi le banc de mesure de mac-pilote, qui juge des délais à 50 ms près :
# une compilation ou un simulateur lancé pendant une passe la fausse (vécu le 25/12/2026).
# Son lanceur pose ce fichier au début d'une passe et le retire à la fin ; on n'y touche pas.
# À appeler avant tout xcodebuild et tout démarrage de simulateur.
attendre_mesure() {
  local temoin=$HOME/.mac-pilote-vm/MESURE-EN-COURS
  [ -e "$temoin" ] && echo "Mesure mac-pilote en cours : j'attends sa fin (une passe peut durer plusieurs heures)."
  while [ -e "$temoin" ]; do sleep 30; done
}

# Dans l'autre sens, mac-pilote lit ce témoin avant d'ouvrir une mesure : il existe tant qu'un
# outil compile ou tient un simulateur. À appeler depuis la racine du dossier ; `liberer` va
# dans le `trap … EXIT` de l'outil. Un témoin de plus de 90 minutes ne compte plus pour personne.
OCCUPE=.essais-en-cours
occuper() { attendre_mesure; date '+%F %T' >"$OCCUPE"; }
liberer() { rm -f "$OCCUPE"; }

# L'audio du Mac ne tourne que Mac pleinement réveillé (#138). Sans personne au clavier, le
# MacBook s'assoupit au bout d'une minute (`pmset` : sleep 1) ; un `caffeinate -s` l'empêche de
# dormir tout à fait et il reste entre deux (« DarkWake » dans `pmset -g log`) : réseau et
# calcul actifs, donc ssh et xcodebuild marchent, mais écran éteint et audio à l'arrêt. Un son
# lancé là ne rend jamais la main, et iOS arrête l'app simulée dès qu'elle ouvre le micro
# (« RPC timeout »). Les essais du 25 et du 26/12/2026 ont échoué ainsi, et seulement ainsi.
# Contrôle : un son du système, joué à volume nul, doit rendre la main en quelques secondes.
audio_mac() {
  {
    afplay -v 0 /System/Library/Sounds/Tink.aiff & local lecture=$!
    ( sleep 8; kill "$lecture" ) & local garde=$!
    wait "$lecture"; local code=$?
    kill "$garde"; wait "$garde"
  } 2>/dev/null
  return "$code"
}
# Réveille le Mac comme le ferait une touche du clavier, puis l'empêche de s'assoupir tant que
# l'outil appelant vit. L'écran s'allume au réveil et peut se rééteindre ensuite (mac-pilote
# l'éteint après quelques minutes sans geste) : écran éteint mais Mac éveillé, l'audio tourne.
# Rend la main quand l'audio répond ; échoue s'il ne répond toujours pas.
eveiller() {
  caffeinate -u -t 5 >/dev/null 2>&1 &
  caffeinate -i -w $$ >/dev/null 2>&1 &
  local essai; for essai in 1 2 3 4 5; do audio_mac && return 0; done
  return 1
}
AUDIO_BLOQUE="l'audio du Mac ne répond pas, même Mac réveillé (README, « Application iOS », dépannage)"

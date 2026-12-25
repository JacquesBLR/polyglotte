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
  [ -e "$temoin" ] && echo "Mesure mac-pilote en cours : j'attends sa fin (une passe dure 45 à 65 minutes)."
  while [ -e "$temoin" ]; do sleep 60; done
}

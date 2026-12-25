#!/bin/bash
# Sur le MacBook : dépendances npm, projet Xcode de l'app et ses pods (`expo prebuild` refait
# `app/ios` à neuf à chaque fois), puis projet des essais. XcodeGen n'est pas dans le dépôt : il
# est repris de celui d'Atlas, déjà sur le MacBook.
cd "$(dirname "$0")/.." || exit 1
. outils/environnement.sh
mkdir -p journaux
arret() { echo "ARRÊT : $1 (détail : $PWD/journaux/$2)"; exit 1; }
# `preparer.sh essais` : seulement le projet des essais (un fichier d'essai ajouté ou retiré).
if [ "$1" != essais ]; then
  (cd app && npm ci --no-audit --no-fund) >journaux/npm.log 2>&1 || arret "npm ci a échoué" npm.log
  (cd app && CI=1 npx expo prebuild --platform ios) >journaux/prebuild.log 2>&1 || arret "expo prebuild a échoué" prebuild.log
fi
[ -d xcodegen ] || cp -R ../atlas-ios/xcodegen . || arret "XcodeGen est introuvable (../atlas-ios/xcodegen)" prebuild.log
xcodegen/xcodegen/bin/xcodegen generate -q >journaux/xcodegen.log 2>&1 || arret "le projet des essais n'a pas pu être préparé" xcodegen.log
echo "Prêt : $(cd app && node -p 'require("./package.json").version'), $(xcodebuild -version | tr '\n' ' ')"

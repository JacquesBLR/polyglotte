#!/bin/bash
# DGX → MacBook : copie l'app Expo (`app/`) et ce dossier dans ~/Developer/polyglotte-ios, puis
# y installe les dépendances et engendre le projet Xcode (`outils/preparer.sh`).
# Le MacBook, jamais le Mac mini : c'est lui qui porte Xcode et l'équipe de signature.
#   outils/synchro.sh copie : copie seulement, quand ni les dépendances ni app.json n'ont changé.
cd "$(dirname "$0")/../.." || exit 1
rsync -a --delete --exclude node_modules --exclude dist --exclude .expo --exclude ios \
  --exclude android --exclude build --exclude .claude app/ macbook:Developer/polyglotte-ios/app/ &&
rsync -a --delete --exclude app --exclude build --exclude images --exclude journaux --exclude xcodegen \
  --exclude '.sim*' --exclude .essais-en-cours --exclude Local.xcconfig --exclude '*.xcodeproj' \
  ios/ macbook:Developer/polyglotte-ios/ || exit 1
[ "$1" = copie ] && exec ssh macbook 'cd ~/Developer/polyglotte-ios && outils/preparer.sh essais'
ssh macbook 'cd ~/Developer/polyglotte-ios && outils/preparer.sh'

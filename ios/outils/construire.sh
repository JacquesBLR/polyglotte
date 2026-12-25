#!/bin/bash
# Sur le MacBook : compile l'app pour le simulateur, en Release (le JavaScript est embarqué, sans
# serveur Metro). Rien n'est signé. Sortie : app/build/Polyglotte.app.
cd "$(dirname "$0")/.." || exit 1
. outils/environnement.sh
mkdir -p journaux
occuper; trap liberer EXIT
rm -rf app/build
# `nice` : la compilation prend tous les cœurs ; elle cède le pas à ce qui tourne déjà sur le MacBook.
(cd app && CI=1 nice -n 10 npx expo run:ios --configuration Release --device generic --output ./build) >journaux/simulateur.log 2>&1 ||
  { grep -E "error:|❌" journaux/simulateur.log | sort -u | head -10; echo "ARRÊT : la compilation a échoué (détail : $PWD/journaux/simulateur.log)"; exit 1; }
echo "Compilée : $PWD/app/build/Polyglotte.app"

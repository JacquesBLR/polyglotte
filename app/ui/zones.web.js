// Zones sûres et clavier — web. Rien à faire ici : les marges d'encoche et d'indicateur
// d'accueil viennent des règles CSS de public/index.html (marqueurs MARGE_* de common.js),
// et le navigateur gère seul son clavier. Interface commune avec zones.native.js.

import { View } from "react-native";

export function ZonesSures({ children }) {
  return children;
}

const AUCUNE = { entete: null, saisie: null, feuille: null, fond: null };

export function useZones() {
  return AUCUNE;
}

export const EcranClavier = View;

export const DEFILEMENT_SAISIE = null;
export const DEFILEMENT_CONVERSATION = null;
export const DEFILEMENT_SUGGESTIONS = null;

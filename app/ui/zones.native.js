// Zones sûres et clavier — natif (iOS / Android), #134. Pendant natif des règles CSS du web :
// mêmes marges (14, 10 et 18 points de public/index.html, moins l'en-tête qui n'a plus besoin
// de dégager l'heure puisque l'encoche est déjà comptée), mais lues sur l'appareil au lieu
// d'être figées — l'encoche d'un iPhone, la barre d'un iPad et l'indicateur d'accueil n'ont
// pas la même hauteur. Interface commune avec zones.web.js.

import { useEffect, useState } from "react";
import { Keyboard, KeyboardAvoidingView, Platform } from "react-native";
import { SafeAreaProvider, useSafeAreaInsets } from "react-native-safe-area-context";

export const ZonesSures = SafeAreaProvider;

// iOS annonce le clavier avant de l'animer (« will ») ; Android seulement après (« did »).
const OUVERTURE = Platform.OS === "ios" ? "keyboardWillShow" : "keyboardDidShow";
const FERMETURE = Platform.OS === "ios" ? "keyboardWillHide" : "keyboardDidHide";

function useClavierOuvert() {
  const [ouvert, setOuvert] = useState(false);
  useEffect(() => {
    const a = Keyboard.addListener(OUVERTURE, () => setOuvert(true));
    const b = Keyboard.addListener(FERMETURE, () => setOuvert(false));
    return () => { a.remove(); b.remove(); };
  }, []);
  return ouvert;
}

// Styles à ajouter aux vues concernées. Clavier ouvert, il recouvre l'indicateur d'accueil :
// garder sa marge laisserait un vide entre la saisie et le clavier.
export function useZones() {
  const marges = useSafeAreaInsets();
  const bas = useClavierOuvert() ? 0 : marges.bottom;
  return {
    entete: { paddingTop: marges.top + 8 },
    saisie: { paddingBottom: 10 + bas },
    feuille: { paddingBottom: 18 + bas },
    fond: { paddingBottom: bas },
  };
}

// Racine d'un écran qui porte un champ de saisie en bas : elle se réduit de la hauteur du
// clavier, ce qui remonte le champ au lieu de le laisser dessous. Android redimensionne déjà
// la fenêtre lui-même.
export function EcranClavier(props) {
  return <KeyboardAvoidingView behavior={Platform.OS === "ios" ? "padding" : undefined} {...props} />;
}

// Zone défilante qui contient des champs : elle garde le champ actif au-dessus du clavier, et
// un bouton touché clavier ouvert répond du premier coup au lieu de seulement le fermer.
export const DEFILEMENT_SAISIE = { automaticallyAdjustKeyboardInsets: true, keyboardShouldPersistTaps: "handled" };

// Le fil de la conversation vit dans un EcranClavier, qui fait déjà la place du clavier : pas
// d'ajustement automatique ici, il compterait deux fois. Faire défiler le fil ferme le clavier,
// pour relire la réponse du tuteur sur tout l'écran.
export const DEFILEMENT_CONVERSATION = { keyboardShouldPersistTaps: "handled", keyboardDismissMode: "on-drag" };
export const DEFILEMENT_SUGGESTIONS = { keyboardShouldPersistTaps: "handled" };

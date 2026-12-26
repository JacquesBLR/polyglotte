// Retire du projet iOS le droit « push » (`aps-environment`) que le greffon expo-notifications
// ajoute d'office, sans option pour s'en passer (son `withNotificationsIOS`).
//
// Polyglotte n'envoie aucune notification push : ses rappels sont locaux, planifiés sur
// l'appareil (`notify/notify.native.js`). Or ce droit exige un profil de signature propre à
// l'app, que Xcode ne crée qu'avec un compte Apple connecté : l'installation sur iPhone
// échouait sur « No Accounts » (#142), alors que le profil générique de l'équipe, déjà sur le
// MacBook, suffit aux autres apps du parc.
//
// Dans app.json, ce greffon se place AVANT « expo-notifications » : les retouches d'un même
// fichier s'exécutent dans l'ordre inverse de leur déclaration, celle-ci passe donc après.
const { withEntitlementsPlist } = require("expo/config-plugins");

module.exports = function sansPush(config) {
  return withEntitlementsPlist(config, (c) => {
    delete c.modResults["aps-environment"];
    return c;
  });
};

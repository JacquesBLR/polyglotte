// Le droit « push » ne doit pas revenir dans le projet iOS (#142) : avec lui, l'installation
// sur iPhone exige un compte Apple connecté dans Xcode et échoue sur « No Accounts ».

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import Module, { createRequire } from "node:module";
import { test } from "node:test";

const require = createRequire(import.meta.url);

// `expo/config-plugins` n'est pas installé à la racine du dépôt : `withEntitlementsPlist` est
// rejoué tel que le greffon expo-notifications s'en sert (il reçoit la configuration, dont
// `modResults` est le contenu du fichier de droits, et la rend).
const retouches = [];
const charger = Module._load;
Module._load = function (nom, ...reste) {
  if (nom === "expo/config-plugins") {
    return { withEntitlementsPlist: (config, retouche) => { retouches.push(retouche); return config; } };
  }
  return charger.call(this, nom, ...reste);
};
const sansPush = require("../app/plugins/sans-push.js");
Module._load = charger;

test("le greffon retire le droit push et laisse les autres droits", () => {
  retouches.length = 0;
  sansPush({ name: "Polyglotte" });
  assert.equal(retouches.length, 1);
  const rendu = retouches[0]({ modResults: { "aps-environment": "development", "com.apple.developer.autre": true } });
  assert.deepEqual(rendu.modResults, { "com.apple.developer.autre": true });
});

test("dans app.json, il est déclaré avant expo-notifications, donc exécuté après lui", () => {
  const greffons = JSON.parse(readFileSync(new URL("../app/app.json", import.meta.url), "utf8")).expo.plugins
    .map((g) => (Array.isArray(g) ? g[0] : g));
  const lui = greffons.indexOf("./plugins/sans-push");
  const notifications = greffons.indexOf("expo-notifications");
  assert.notEqual(lui, -1, "le greffon sans-push est absent d'app.json");
  assert.notEqual(notifications, -1);
  assert.ok(lui < notifications,
    "placé après expo-notifications, il s'exécuterait avant lui et le droit push reviendrait");
});

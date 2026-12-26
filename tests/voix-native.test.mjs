// Couche vocale native (app/speech/speech.native.js) : la voix du serveur vocal, son repli
// sur la voix du système, le micro du système et celui du serveur (#134), la bascule du
// premier vers le second quand la reconnaissance du système échoue (#140).
//
// Les modules natifs sont simulés. Chaque faux reprend l'interface du paquet installé, relue
// dans node_modules (expo-audio 57.0.5, expo-file-system 57.0.7, expo-speech 57.0.3,
// expo-speech-recognition 57.0.0, fetch d'Expo 57.0.34) : un appel qui n'existe pas dans le
// vrai paquet n'existe pas ici non plus. C'est ce qui aurait attrapé `file.writeBytes` et la
// pièce jointe `{ uri, name, type }`, deux appels écrits de mémoire qui échouaient à chaque
// fois sur un iPhone.

import assert from "node:assert/strict";
import { register } from "node:module";
import { test, beforeEach } from "node:test";

// ---------- Faux natifs ----------

const attends = (ms = 5) => new Promise((r) => setTimeout(r, ms));
const differe = () => {
  let resoudre, rejeter;
  const promesse = new Promise((ok, ko) => { resoudre = ok; rejeter = ko; });
  return { promesse, resoudre, rejeter };
};

const journal = []; // ordre des appels natifs qui comptent
const disque = new Map(); // adresse → contenu
const lecteurs = [];
const enregistreurs = [];
const dits = []; // énoncés passés à la voix du système
let sessionLente = null; // promesse à attendre avant d'appliquer un réglage de session
let microAutorise = true;

class Lecteur {
  constructor(uri, options = {}) {
    this.uri = uri; this.options = options; this.joue = false; this.retire = false;
    this.ecouteurs = new Set();
  }
  setPlaybackRate(vitesse) { this.vitesse = vitesse; }
  addListener(nom, rappel) {
    assert.equal(nom, "playbackStatusUpdate");
    this.ecouteurs.add(rappel);
    return { remove: () => this.ecouteurs.delete(rappel) };
  }
  play() { this.joue = true; journal.push("lecture"); }
  pause() { this.joue = false; }
  // Comme le vrai : `remove()` raye le lecteur du registre natif, il ne l'arrête pas.
  remove() { this.retire = true; }
  finit() { this.joue = false; for (const r of [...this.ecouteurs]) r({ didJustFinish: true }); }
}

class Enregistreur {
  constructor(options) {
    this.options = options; this.etat = "neuf";
    this.uri = `file:///cache/recording-${enregistreurs.length}.m4a`;
    enregistreurs.push(this);
  }
  // L'encodeur AAC d'Apple refuse un débit trop haut pour la fréquence : en 16 kHz mono, rien
  // au-dessus de 48 kbit/s (mesuré avec `afconvert` et lu dans le journal du simulateur, le
  // 26/12/2026). `prepareToRecord()` rend alors faux, et expo-audio lève cette erreur.
  async prepareToRecordAsync() {
    await attends(1);
    const { sampleRate, numberOfChannels, bitRate } = this.options;
    if (sampleRate === 16000 && numberOfChannels === 1 && bitRate > 48000) {
      throw new Error("Failed to prepare recorder");
    }
    this.etat = "prêt";
  }
  record() { this.etat = "enregistre"; disque.set(this.uri, new Uint8Array([1, 2, 3])); }
  async stop() { this.etat = "arrêté"; }
}

// `File` d'expo-file-system : `write(chaîne | Uint8Array)`, `bytes()`, `name` — et pas de
// `writeBytes`, qui n'existe que sur un FileHandle.
class Fichier {
  constructor(...morceaux) { this.uri = morceaux.join("/"); }
  get name() { return this.uri.split("/").pop(); }
  create() { disque.set(this.uri, new Uint8Array()); }
  write(contenu) {
    if (typeof contenu !== "string" && !(contenu instanceof Uint8Array)) throw new TypeError("write");
    disque.set(this.uri, contenu);
  }
  async bytes() { return disque.get(this.uri); }
  delete() { disque.delete(this.uri); }
}

const SR = {
  ecouteurs: new Map(),
  demarrages: [],
  isRecognitionAvailable: () => true,
  async requestPermissionsAsync() { await attends(1); return { granted: microAutorise }; },
  addListener(nom, rappel) {
    if (!this.ecouteurs.has(nom)) this.ecouteurs.set(nom, new Set());
    this.ecouteurs.get(nom).add(rappel);
    return { remove: () => this.ecouteurs.get(nom).delete(rappel) };
  },
  start(options) { journal.push("micro"); this.demarrages.push(options); },
  stop() {},
  emet(nom, evenement) { for (const r of [...(this.ecouteurs.get(nom) || [])]) r(evenement); },
};

globalThis.__natif = {
  audio: {
    AudioModule: { AudioRecorder: Enregistreur },
    AudioQuality: { HIGH: 96 },
    IOSOutputFormat: { MPEG4AAC: "aac " },
    createAudioPlayer: (uri, options) => { const l = new Lecteur(uri, options); lecteurs.push(l); return l; },
    requestRecordingPermissionsAsync: async () => { await attends(1); return { granted: microAutorise }; },
    setAudioModeAsync: async (mode) => {
      if (sessionLente) await sessionLente;
      journal.push(mode.allowsRecording ? "session micro" : "session lecture");
    },
  },
  fichiers: { File: Fichier, Paths: { cache: "file:///cache" } },
  voix: {
    speak: (texte, options) => { dits.push(texte); if (options.onDone) setTimeout(options.onDone, 0); },
    stop: () => {},
  },
  rn: { Platform: { OS: "ios", select: (choix) => choix.ios ?? choix.default } },
};
// Le module de reconnaissance est chargé par `require`, paresseusement.
globalThis.require = (nom) => {
  if (nom === "expo-speech-recognition") return { ExpoSpeechRecognitionModule: SR };
  throw new Error(`module absent : ${nom}`);
};

// `FormData` tel qu'Expo le corrige : les pièces sont gardées telles quelles.
globalThis.FormData = class {
  constructor() { this._parts = []; }
  append(nom, valeur) { this._parts.push([String(nom), typeof valeur === "object" ? valeur : String(valeur)]); }
  entries() { return this._parts; }
};

const requetesVoix = []; // { text, lang }
const envois = []; // pièces reçues par /stt
let voixEnPanne = false;
let voixEnAttente = new Map(); // texte → promesse différée
let transcription = "Grüezi mitenand";

// Le `fetch` d'Expo (expo/src/winter/fetch/convertFormData.ts) : une pièce est une chaîne, un
// Blob, ou un objet qui porte `bytes` ; tout le reste lève une erreur.
globalThis.fetch = async (url, init) => {
  if (url.endsWith("/tts")) {
    const corps = JSON.parse(init.body);
    requetesVoix.push(corps);
    const attente = voixEnAttente.get(corps.text);
    if (attente) await attente.promesse;
    if (voixEnPanne) throw new Error("réseau");
    return { ok: true, status: 200, arrayBuffer: async () => new Uint8Array([82, 73, 70, 70]).buffer };
  }
  const pieces = {};
  for (const [nom, piece] of init.body.entries()) {
    if (typeof piece === "string") pieces[nom] = piece;
    else if (piece instanceof Blob) pieces[nom] = { octets: new Uint8Array(await piece.arrayBuffer()), nom: piece.name };
    else if (typeof piece === "object" && "bytes" in piece) pieces[nom] = { octets: await piece.bytes(), nom: piece.name };
    else throw new Error("Unsupported FormDataPart implementation");
  }
  envois.push(pieces);
  // FastAPI ne voit un téléversement que si la pièce porte un nom de fichier.
  if (!pieces.file || typeof pieces.file.nom !== "string") return { ok: false, status: 422 };
  return { ok: true, status: 200, json: async () => ({ text: transcription }) };
};

const SOURCES = {
  "expo-audio": `const n = globalThis.__natif.audio;
    export const AudioModule = n.AudioModule, AudioQuality = n.AudioQuality, IOSOutputFormat = n.IOSOutputFormat;
    export const createAudioPlayer = (...a) => n.createAudioPlayer(...a);
    export const requestRecordingPermissionsAsync = (...a) => n.requestRecordingPermissionsAsync(...a);
    export const setAudioModeAsync = (...a) => n.setAudioModeAsync(...a);`,
  "expo-file-system": "export const File = globalThis.__natif.fichiers.File, Paths = globalThis.__natif.fichiers.Paths;",
  "expo-speech": `export const speak = (...a) => globalThis.__natif.voix.speak(...a);
    export const stop = (...a) => globalThis.__natif.voix.stop(...a);`,
  "react-native": "export const Platform = globalThis.__natif.rn.Platform;",
};
register("data:text/javascript," + encodeURIComponent(`
const SOURCES = ${JSON.stringify(SOURCES)};
export async function resolve(spec, ctx, next) {
  if (SOURCES[spec]) {
    return { url: "data:text/javascript," + encodeURIComponent(SOURCES[spec]), shortCircuit: true };
  }
  return next(spec, ctx);
}`));

const speech = await import("../app/speech/speech.native.js");

// Catalan : micro du système, voix du serveur. Suisse allemand : tout par le serveur.
const CA = { ttsPrefixes: ["ca"], stt: "ca-ES", support: "full", voixServeur: true };
const FR = { ttsPrefixes: ["fr"], stt: "fr-FR", support: "full" };
const DE = { ttsPrefixes: ["de"], stt: "de-CH", support: "partial" };

beforeEach(async () => {
  sessionLente = null; microAutorise = true; voixEnPanne = false; voixEnAttente = new Map();
  speech.configure({ voiceUrl: "https://serveur.test" });
  speech.stopSpeaking();
  SR.emet("end"); // clôt une écoute laissée ouverte par le test précédent
  await attends();
  journal.length = 0; lecteurs.length = 0; enregistreurs.length = 0; dits.length = 0;
  requetesVoix.length = 0; envois.length = 0; SR.demarrages.length = 0;
});

// ---------- Voix ----------

test("voix du serveur : le son reçu est écrit, puis joué en gardant la session audio", async () => {
  speech.speak("Bon dia!", CA);
  await attends();
  assert.deepEqual(requetesVoix, [{ text: "Bon dia!", lang: "ca-ES" }]);
  assert.equal(lecteurs.length, 1);
  assert.match(lecteurs[0].uri, /\.wav$/);
  assert.equal(disque.get(lecteurs[0].uri).length, 4, "le WAV est sur le disque quand le lecteur l'ouvre");
  assert.equal(lecteurs[0].joue, true);
  assert.equal(lecteurs[0].options.keepAudioSessionActive, true,
    "sinon la session tombe 100 ms après chaque pause, sous le micro qui s'ouvre");
  assert.deepEqual(journal, ["session lecture", "lecture"]);
  assert.deepEqual(dits, [], "la voix du système ne double pas celle du serveur");
});

test("fin d'une phrase : la suivante est lue et le fichier de la première est supprimé", async () => {
  speech.speak("Una.", { ...CA, queue: true });
  speech.speak("Dues.", { ...CA, queue: true });
  await attends();
  assert.deepEqual(requetesVoix.map((r) => r.text), ["Una."]);
  const premier = lecteurs[0];
  premier.finit();
  await attends();
  assert.deepEqual(requetesVoix.map((r) => r.text), ["Una.", "Dues."]);
  assert.equal(disque.has(premier.uri), false);
  assert.equal(lecteurs[1].joue, true);
});

test("serveur vocal en panne : la voix du système prend le relais, dans l'ordre", async () => {
  voixEnPanne = true;
  speech.speak("Una.", { ...CA, queue: true });
  speech.speak("Dues.", { ...CA, queue: true });
  await attends(20);
  assert.equal(lecteurs.length, 0);
  assert.deepEqual(dits, ["Una.", "Dues."]);
});

test("requête périmée qui échoue après coup : la lecture en cours continue et la file avance", async () => {
  const lente = differe();
  voixEnAttente.set("Ancienne.", lente);
  speech.speak("Ancienne.", CA);
  await attends();
  speech.speak("Nouvelle.", CA); // remplace la première, encore en attente du serveur
  await attends();
  const lecteur = lecteurs[0];
  assert.equal(lecteur.joue, true);
  lente.rejeter(new Error("réseau")); // la première requête échoue enfin
  await attends();
  assert.equal(lecteur.joue, true, "la lecture qui l'a remplacée n'est pas détruite");
  assert.equal(lecteur.retire, false);
  speech.speak("Suite.", { ...CA, queue: true });
  lecteur.finit();
  await attends();
  assert.deepEqual(requetesVoix.map((r) => r.text), ["Ancienne.", "Nouvelle.", "Suite."]);
  assert.deepEqual(dits, [], "l'énoncé remplacé ne retombe pas sur la voix du système");
});

test("un nouvel énoncé fait taire la voix du système restée en attente", async () => {
  const reglage = differe();
  sessionLente = reglage.promesse;
  speech.speak("Bonjour.", FR); // voix du système, en attente du réglage de session
  await attends();
  speech.speak("Bon dia!", CA); // la remplace
  sessionLente = null;
  reglage.resoudre();
  await attends(20);
  assert.deepEqual(dits, []);
  assert.equal(lecteurs.at(-1).joue, true);
});

// ---------- Micro du système ----------

// Comme l'écran : seuls la langue et son niveau de support sont passés au micro. La préférence
// `voixServeur` ne l'est pas — elle ne vaut que pour la synthèse.
function ecoute(langue) {
  const vu = { debuts: 0, fins: 0, resultats: [], erreurs: [] };
  const indications = []; // ce que la ligne d'état affiche pendant l'écoute
  const micro = speech.createRecognizer({
    lang: langue.stt, support: langue.support,
    onStart: () => vu.debuts++, onEnd: () => vu.fins++,
    onInterim: (texte) => indications.push(texte),
    onResult: (texte) => vu.resultats.push(texte), onError: (message) => vu.erreurs.push(message),
  });
  return { micro, vu, indications };
}

test("ouvrir le micro coupe la voix du tuteur, puis règle la session avant d'écouter", async () => {
  speech.speak("Una frase molt llarga.", CA);
  await attends();
  const lecteur = lecteurs[0];
  journal.length = 0;
  const { micro } = ecoute(CA);
  micro.start();
  assert.equal(lecteur.joue, false, "mis en pause : `remove()` seul le laisserait parler");
  assert.equal(lecteur.retire, true);
  await attends();
  assert.deepEqual(journal, ["session micro", "micro"]);
  assert.equal(SR.demarrages[0].lang, "ca-ES");
});

test("micro du système : la phrase reconnue est rendue une fois, à la fermeture", async () => {
  const { micro, vu } = ecoute(CA);
  micro.start();
  await attends();
  SR.emet("start");
  SR.emet("result", { isFinal: false, results: [{ transcript: "Bon" }] });
  SR.emet("result", { isFinal: true, results: [{ transcript: "Bon dia " }] });
  assert.deepEqual(vu.resultats, []);
  SR.emet("end");
  assert.deepEqual(vu, { debuts: 1, fins: 1, resultats: ["Bon dia"], erreurs: [] });
});

test("micro du système : rien reconnu, l'élève est prévenu et l'écoute se referme", async () => {
  const { micro, vu } = ecoute(CA);
  micro.start();
  await attends();
  SR.emet("start");
  SR.emet("nomatch");
  SR.emet("end");
  assert.equal(vu.erreurs.length, 1);
  assert.match(vu.erreurs[0], /rien entendu/);
  assert.equal(vu.fins, 1);
  assert.deepEqual(vu.resultats, []);
});

test("micro du système : un second appui pendant l'ouverture ne relance pas l'écoute", async () => {
  const { micro, vu } = ecoute(CA);
  micro.start();
  micro.start();
  await attends();
  micro.start();
  await attends();
  assert.equal(SR.demarrages.length, 1);
  SR.emet("start");
  SR.emet("result", { isFinal: true, results: [{ transcript: "Bona tarda" }] });
  SR.emet("end");
  assert.deepEqual(vu.resultats, ["Bona tarda"]);
  micro.start(); // l'écoute refermée, le micro se rouvre normalement
  await attends();
  assert.equal(SR.demarrages.length, 2);
});

test("micro refusé : message clair, et le micro reste utilisable ensuite", async () => {
  microAutorise = false;
  const { micro, vu } = ecoute(CA);
  micro.start();
  await attends();
  assert.match(vu.erreurs[0], /refusé/);
  assert.equal(SR.demarrages.length, 0);
  microAutorise = true;
  micro.start();
  await attends();
  assert.equal(SR.demarrages.length, 1);
});

// ---------- Micro du serveur vocal ----------

test("micro du serveur : l'enregistrement part sous une forme que le fetch d'Expo accepte", async () => {
  const { micro, vu } = ecoute(DE);
  await micro.start();
  assert.equal(enregistreurs.length, 1);
  assert.equal(enregistreurs[0].etat, "enregistre");
  assert.equal(enregistreurs[0].options.extension, ".m4a");
  await micro.stop();
  assert.deepEqual(vu.erreurs, []);
  assert.deepEqual(vu.resultats, ["Grüezi mitenand"]);
  assert.equal(envois.length, 1);
  assert.equal(envois[0].lang, "de-CH");
  assert.deepEqual([...envois[0].file.octets], [1, 2, 3]);
  assert.match(envois[0].file.nom, /\.m4a$/, "sans nom de fichier, le serveur refuse la pièce");
  assert.equal(disque.has(enregistreurs[0].uri), false, "l'enregistrement est supprimé après l'envoi");
});

test("micro du serveur : deux appuis rapprochés n'ouvrent qu'un enregistreur", async () => {
  const { micro, vu } = ecoute(DE);
  const premier = micro.start();
  const second = micro.start();
  await Promise.all([premier, second]);
  assert.equal(enregistreurs.length, 1);
  assert.equal(vu.debuts, 1);
  await micro.stop();
  assert.equal(enregistreurs[0].etat, "arrêté");
});

// ---------- Bascule du micro du système vers celui du serveur (#140) ----------

// Ce que le module iOS émet quand le moteur d'Apple échoue : « start », « error », puis
// « end » (ExpoSpeechRecognizer.swift : toute erreur est suivie de `reset`, qui clôt l'écoute).
async function echecDuSysteme(micro, erreur = "audio-capture") {
  micro.start();
  await attends();
  SR.emet("start");
  SR.emet("error", { error: erreur, message: "" });
  SR.emet("end");
  await attends();
}

test("reconnaissance du système en échec : le micro du serveur prend la suite, sans message d'erreur", async () => {
  const { micro, vu, indications } = ecoute(CA);
  await echecDuSysteme(micro);
  assert.deepEqual(vu.erreurs, [], "« Le micro est indisponible » n'est pas affiché");
  assert.equal(enregistreurs.length, 1);
  assert.equal(enregistreurs[0].etat, "enregistre");
  assert.deepEqual([vu.debuts, vu.fins], [2, 1], "l'écoute du système est close, celle du serveur ouverte");
  assert.match(indications.at(-1), /retouche le micro/);
  await micro.stop();
  assert.deepEqual(vu.resultats, ["Grüezi mitenand"]);
  assert.equal(envois[0].lang, "ca-ES");
  assert.equal(vu.fins, 2);
});

test("après une bascule, les écoutes suivantes passent par le serveur sans réessayer le système", async () => {
  const { micro, vu } = ecoute(CA);
  await echecDuSysteme(micro, "language-not-supported");
  await micro.stop();
  await micro.start();
  assert.equal(SR.demarrages.length, 1);
  assert.equal(enregistreurs.length, 2);
  await micro.stop();
  assert.deepEqual(vu.resultats, ["Grüezi mitenand", "Grüezi mitenand"]);
  assert.deepEqual(vu.erreurs, []);
});

test("sans serveur vocal, l'échec du système est dit à l'élève", async () => {
  speech.configure({ voiceUrl: "" });
  const { micro, vu } = ecoute(FR);
  await echecDuSysteme(micro);
  assert.equal(vu.erreurs.length, 1);
  assert.match(vu.erreurs[0], /micro est indisponible/);
  assert.equal(enregistreurs.length, 0);
  assert.deepEqual([vu.debuts, vu.fins], [1, 1]);
});

test("pas de bascule quand le système refuse l'accès ou n'a rien entendu", async () => {
  const refus = ecoute(CA);
  await echecDuSysteme(refus.micro, "not-allowed");
  assert.match(refus.vu.erreurs[0], /refusé/);
  const silence = ecoute(CA);
  await echecDuSysteme(silence.micro, "no-speech");
  assert.match(silence.vu.erreurs[0], /rien entendu/);
  assert.equal(enregistreurs.length, 0);
});

test("une phrase reconnue avant l'erreur est rendue, sans bascule", async () => {
  const { micro, vu } = ecoute(CA);
  micro.start();
  await attends();
  SR.emet("start");
  SR.emet("result", { isFinal: true, results: [{ transcript: "Bon dia" }] });
  SR.emet("error", { error: "network", message: "" });
  SR.emet("end");
  await attends();
  assert.deepEqual(vu.resultats, ["Bon dia"]);
  assert.deepEqual(vu.erreurs, []);
  assert.equal(enregistreurs.length, 0);
});

test("bascule sur un micro du serveur qui ne s'ouvre pas : l'erreur est dite, l'appui suivant réessaie", async () => {
  const { micro, vu } = ecoute(CA);
  micro.start();
  await attends();
  SR.emet("start");
  SR.emet("error", { error: "audio-capture", message: "" });
  microAutorise = false; // l'enregistreur du serveur se voit refuser le micro
  SR.emet("end");
  await attends();
  assert.equal(vu.erreurs.length, 1);
  assert.deepEqual([vu.debuts, vu.fins], [1, 1], "rien ne reste ouvert à l'écran");
  microAutorise = true;
  await micro.start();
  assert.equal(enregistreurs.at(-1).etat, "enregistre");
  assert.equal(vu.debuts, 2);
});

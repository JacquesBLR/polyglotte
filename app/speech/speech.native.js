// Couche vocale NATIVE (iOS / Android) — interface identique à speech.web.js :
//   ttsAvailable(), configure(opts), pickVoice(ttsPrefixes), onVoicesChanged(cb),
//   messageMicroIndisponible(),
//   speak(text, opts), stopSpeaking(), primeSpeech(), recognitionAvailable(),
//   createRecognizer(opts).
//
// Deux moteurs, comme sur le web :
//   - système : expo-speech pour la synthèse, expo-speech-recognition pour la
//     reconnaissance (SFSpeechRecognizer sur iOS, SpeechRecognizer sur Android) ;
//   - serveur vocal du DGX (Whisper + Piper) pour les langues au support
//     *partiel* quand son URL est configurée (#45), avec repli sur le système.
// Et dans l'autre sens : quand la reconnaissance du système échoue, le micro du serveur
// prend la suite (#140).
//
// expo-speech-recognition est un module natif tiers : absent de l'app Expo Go,
// il n'existe que dans un build de développement (#37). Son chargement est donc
// tenté paresseusement — sans lui, l'écran bascule proprement sur le clavier.

import {
  AudioModule, AudioQuality, IOSOutputFormat, createAudioPlayer,
  requestRecordingPermissionsAsync, setAudioModeAsync,
} from "expo-audio";
import { File, Paths } from "expo-file-system";
import * as Speech from "expo-speech";
import { Platform } from "react-native";

export function ttsAvailable() {
  return true;
}

// ---------- Reconnaissance système (module natif optionnel) ----------

let srModule;
function speechRecognition() {
  if (srModule === undefined) {
    try {
      srModule = require("expo-speech-recognition").ExpoSpeechRecognitionModule;
    } catch (_) {
      srModule = null; // binaire sans le module natif (Expo Go) : saisie clavier
    }
  }
  return srModule;
}

// ---------- Serveur vocal distant (#45) ----------

const remote = { url: "" };

// `onAvis` fait partie de l'interface commune (#67, #75) mais ne sert qu'au web :
// expo-speech n'a pas de liste de voix à charger de façon asynchrone, et ne se tait donc
// pas sans raison. Le paramètre est accepté et ignoré.
export function configure({ voiceUrl } = {}) {
  remote.url = (voiceUrl || "").trim().replace(/\/+$/, "");
}

function remoteActive(opts) {
  // `voixServeur` : langue dont seule la synthèse gagne à passer par le serveur (#79).
  return !!remote.url && (opts.support === "partial" || !!opts.voixServeur);
}

// ---------- Session audio ----------

// iOS n'a qu'une session audio : en enregistrement pour le micro, en lecture pour la voix —
// sinon la voix sort dans l'écouteur, presque inaudible, ou se tait quand l'interrupteur
// latéral est sur silencieux (le pendant natif de #129). Chaque réglage est asynchrone : ils
// passent tous par cette file pour s'appliquer dans l'ordre demandé. Sans elle, un passage
// en lecture resté en attente pouvait tomber après l'ouverture du micro et lui retirer la
// session.
let fileSession = Promise.resolve();
function reglerSession(enregistrement) {
  const reglage = fileSession.then(() =>
    setAudioModeAsync({ allowsRecording: enregistrement, playsInSilentMode: true }));
  fileSession = reglage.catch(() => { /* l'appelant décide ; la file continue */ });
  return reglage;
}

// ---------- Synthèse ----------

let rQueue = [];
let rCurrent = null; // { player, file, sub }
let rPlaying = false;
let rGen = 0; // incrémenté par stopSpeaking() : périme les lectures en vol
let ttsSeq = 0;

function disposeCurrent() {
  if (!rCurrent) return;
  const { player, file, sub } = rCurrent;
  rCurrent = null;
  try { sub.remove(); } catch (_) { /* déjà retiré, ou pas encore posé */ }
  // `remove()` ne fait que rayer le lecteur du registre natif : sans `pause()`, la phrase en
  // cours continuait jusqu'au bout, par-dessus le micro qui venait de s'ouvrir.
  try { player.pause(); } catch (_) { /* déjà libéré */ }
  try { player.remove(); } catch (_) { /* déjà libéré */ }
  try { file.delete(); } catch (_) { /* déjà supprimé */ }
}

function stopRemoteSpeech() {
  rQueue = [];
  rPlaying = false;
  rGen++;
  disposeCurrent();
}

async function pumpRemote() {
  if (rPlaying || !rQueue.length) return;
  rPlaying = true;
  const job = rQueue.shift();
  const gen = rGen;
  // Un état de lecture peut être notifié plusieurs fois : ne clore qu'une fois.
  let closed = false;
  const done = (fallback) => {
    if (closed || gen !== rGen) return; // déjà clos, ou arrêté entre-temps
    closed = true;
    rPlaying = false;
    if (fallback) speakLocal(job.text, { ...job.opts, queue: true }); // repli voix système
    else if (job.opts.onEnd) job.opts.onEnd();
    pumpRemote();
  };
  let file = null;
  try {
    const resp = await fetch(remote.url + "/tts", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ text: job.text, lang: job.opts.stt || "" }),
    });
    if (!resp.ok) throw new Error();
    // Piper renvoie du WAV : on l'écrit dans le cache, le lecteur lit un fichier.
    const bytes = new Uint8Array(await resp.arrayBuffer());
    file = new File(Paths.cache, `polyglotte-tts-${Date.now()}-${ttsSeq++}.wav`);
    file.create({ overwrite: true });
    // `write`, pas `writeBytes` : ce dernier n'existe que sur un FileHandle (`file.open()`).
    // L'appeler ici levait une TypeError à chaque phrase, et la voix du serveur n'était
    // jamais jouée — toute langue retombait en silence sur la voix du système.
    file.write(bytes);

    // stopSpeaking() a pu tomber pendant la requête (le micro vient de s'ouvrir) : ne pas
    // parler quand même, et ne pas lui reprendre la session. Sinon elle passe en lecture :
    // la laisser en enregistrement rendrait la voix inaudible.
    if (gen === rGen) await reglerSession(false);
    if (gen !== rGen) {
      try { file.delete(); } catch (_) { /* déjà supprimé */ }
      return;
    }
    // `keepAudioSessionActive` : sans lui, expo-audio désactive la session 100 ms après
    // chaque pause et chaque fin de phrase. Couper la parole au tuteur en touchant le micro
    // la retirait donc au micro qui s'ouvrait juste derrière.
    const player = createAudioPlayer(file.uri, { keepAudioSessionActive: true });
    rCurrent = { player, file, sub: null };
    player.setPlaybackRate(job.opts.rate || 1);
    rCurrent.sub = player.addListener("playbackStatusUpdate", (status) => {
      if (status.didJustFinish) { disposeCurrent(); done(false); }
      else if (status.error) { disposeCurrent(); done(true); }
    });
    player.play();
  } catch (_) {
    // Une requête périmée qui échoue après coup ne doit pas détruire la lecture qui l'a
    // remplacée : celle-ci ne se terminerait jamais et la file resterait bloquée.
    if (gen === rGen) disposeCurrent();
    if (file) { try { file.delete(); } catch (__) { /* jamais créé, ou déjà supprimé */ } }
    done(true); // serveur injoignable ou pas de voix : repli
  }
}

// En natif on ne choisit pas une voix précise : on passe la locale du premier
// préfixe et l'OS prend sa meilleure voix. `native` est donc supposé vrai.
export function pickVoice(ttsPrefixes) {
  if (!ttsPrefixes || !ttsPrefixes.length) return null;
  return { voice: null, native: true, name: "voix système", lang: ttsPrefixes[0] };
}

export function onVoicesChanged(_cb) {
  // Les voix système sont disponibles immédiatement : rien à faire.
}

// `queue: true` ajoute l'énoncé à la file au lieu d'interrompre (streaming phrase
// par phrase). Route vers le serveur vocal (Piper) pour les langues au support
// partiel quand il est configuré ; voix système sinon.
export function speak(text, opts = {}) {
  if (remoteActive(opts)) {
    // Tout couper, voix du système comprise : un repli resté en attente du réglage de
    // session parlerait sinon par-dessus le nouvel énoncé.
    if (!opts.queue) stopSpeaking();
    rQueue.push({ text, opts });
    pumpRemote();
    return;
  }
  speakLocal(text, opts);
}

// La voix du système parle une fois la session passée en lecture. Les énoncés gardent
// l'ordre demandé (la file des réglages le garantit) et `lGen` périme ceux qu'une
// interruption a rattrapés pendant le réglage.
let lGen = 0;

function speakLocal(text, { ttsPrefixes = [], rate = 1, onEnd, queue = false } = {}) {
  if (!queue) {
    lGen++;
    Speech.stop();
  }
  const gen = lGen;
  let done = false;
  const finish = () => { if (!done) { done = true; if (onEnd) onEnd(); } };
  reglerSession(false)
    .catch(() => { /* session indisponible : on parle quand même */ })
    .then(() => {
      if (gen !== lGen) { finish(); return; }
      Speech.speak(text, {
        language: ttsPrefixes[0] || undefined,
        rate,
        onDone: finish,
        onStopped: finish,
        onError: finish,
      });
    })
    .catch(finish);
}

export function stopSpeaking() {
  stopRemoteSpeech();
  lGen++;
  Speech.stop();
}

export function primeSpeech() {
  // Pas de restriction de geste utilisateur en natif.
}

// ---------- Reconnaissance ----------

const REC_ERRORS = {
  "not-allowed": "Accès au micro refusé — autorise-le dans les réglages de l'appareil, ou écris ta réponse.",
  "service-not-allowed": "Accès à la reconnaissance vocale refusé — autorise-le dans les réglages de l'appareil, ou écris ta réponse.",
  "no-speech": "Je n'ai rien entendu. Réessaie, ou écris ta réponse.",
  "language-not-supported": "Cet appareil ne reconnaît pas cette langue à l'oral. Écris tes réponses.",
  "audio-capture": "Le micro est indisponible. Tu peux écrire ta réponse.",
  network: "Reconnaissance vocale injoignable (réseau). Tu peux écrire ta réponse.",
};

export function recognitionAvailable() {
  const SR = speechRecognition();
  if (!SR) return false;
  try {
    return SR.isRecognitionAvailable();
  } catch (_) {
    return false;
  }
}

// Délai au-delà duquel une ouverture du micro restée sans nouvelles ne bloque plus un
// nouvel appui.
const OUVERTURE_MAX_MS = 3000;

// Erreurs du micro du système après lesquelles celui du serveur vocal prend la suite : la
// reconnaissance a échoué alors que l'élève a tout autorisé. « audio-capture » en est, parce
// qu'expo-speech-recognition y range toute erreur inconnue du moteur d'Apple
// (`handleRecognitionError`, dans sa source iOS) : le 26/12/2026, un modèle de reconnaissance
// qui ne se chargeait pas donnait « Le micro est indisponible » alors que le micro marchait.
// N'en sont pas : « not-allowed » (l'élève a refusé), « no-speech » (rien entendu),
// « interrupted » et « busy » (passagers).
const BASCULE = new Set(["audio-capture", "network", "language-not-supported", "service-not-allowed"]);

// Retourne { start(), stop() } ou null si la reconnaissance n'est pas disponible.
export function createRecognizer(opts) {
  if (remoteActive(opts)) return createRemoteRecognizer(opts) || createLocalRecognizer(opts);
  // Micro du système d'abord. S'il échoue sur une erreur de BASCULE et qu'un serveur vocal
  // est réglé, le micro du serveur s'ouvre aussitôt à sa place, et sert aussi les écoutes
  // suivantes de ce reconnaisseur : le système n'est pas réessayé à chaque appui.
  let secours = null;
  const local = createLocalRecognizer(opts, () => {
    if (!remote.url) return false;
    secours = createRemoteRecognizer(opts);
    secours.start();
    return true;
  });
  if (!local) return remote.url ? createRemoteRecognizer(opts) : null;
  return {
    start: () => (secours || local).start(),
    stop: () => (secours || local).stop(),
  };
}

// Pendant natif de la version web : ici l'app est une vraie app, sans la limitation de
// WebKit en mode autonome (#65) — le message reste donc générique.
export function messageMicroIndisponible() {
  return "La reconnaissance vocale n'est pas disponible ici — écris tes réponses.";
}

// `basculer` : appelé à la fermeture d'une écoute qui a échoué sur une erreur de BASCULE ; il
// ouvre le micro du serveur et rend vrai, ou rend faux s'il n'y a pas de serveur.
function createLocalRecognizer({ lang, onStart, onInterim, onResult, onError, onEnd }, basculer) {
  const SR = speechRecognition();
  if (!SR || !recognitionAvailable()) return null;
  let subs = [];
  let final = "";
  // Message d'une erreur de BASCULE, retenu jusqu'à la fermeture de l'écoute : il n'est
  // montré que si le micro du serveur ne peut pas prendre la suite.
  let echec = "";
  // Heure de l'appui, jusqu'à la première nouvelle du système (« start », « error » ou
  // « end »). Un second appui dans cet intervalle relançait l'écoute : iOS clôt alors la
  // première, et ce « end » retirait les écouteurs de la seconde, qui tournait sans que
  // personne ne reçoive son résultat. Une heure plutôt qu'un drapeau : si le système ne
  // donnait jamais de nouvelles, le micro redeviendrait utilisable de lui-même.
  let ouverture = 0;

  const cleanup = () => {
    for (const s of subs) { try { s.remove(); } catch (_) { /* déjà retiré */ } }
    subs = [];
  };

  return {
    async start() {
      if (Date.now() - ouverture < OUVERTURE_MAX_MS) return;
      ouverture = Date.now();
      stopSpeaking();
      cleanup();
      final = "";
      echec = "";
      let perm = null;
      try { perm = await SR.requestPermissionsAsync(); } catch (_) { /* traité comme un refus */ }
      if (!perm || !perm.granted) {
        ouverture = 0;
        if (onError) onError(REC_ERRORS["not-allowed"]);
        return;
      }
      subs = [
        SR.addListener("start", () => { ouverture = 0; if (onStart) onStart(); }),
        SR.addListener("result", (event) => {
          const text = event.results?.[0]?.transcript || "";
          if (!text) return;
          if (event.isFinal) final = text.trim();
          else if (onInterim) onInterim(text);
        }),
        // iOS referme l'écoute sans erreur quand il n'a rien reconnu (« nomatch ») : c'est
        // le « no-speech » des navigateurs. Sans ce relais, l'écran restait sur « Je
        // t'écoute… » alors que plus personne n'écoutait.
        SR.addListener("nomatch", () => { if (onError) onError(REC_ERRORS["no-speech"]); }),
        SR.addListener("error", (event) => {
          ouverture = 0;
          if (event.error === "aborted") return;
          const message = REC_ERRORS[event.error]
            || `Erreur du micro (${event.error}). Tu peux écrire ta réponse.`;
          // Le système clôt toujours l'écoute après une erreur (« end ») : la bascule
          // attend ce moment, où il a rendu le micro.
          if (basculer && BASCULE.has(event.error)) echec = message;
          else if (onError) onError(message);
        }),
        // Sur iOS, le résultat final n'arrive qu'une fois la session terminée :
        // on n'envoie le tour qu'à la fermeture, jamais deux fois.
        SR.addListener("end", () => {
          ouverture = 0;
          cleanup();
          const entendu = final;
          const rate = echec;
          final = "";
          echec = "";
          if (onEnd) onEnd();
          if (entendu) { if (onResult) onResult(entendu); return; }
          if (rate && !basculer() && onError) onError(rate);
        }),
      ];
      try {
        await reglerSession(true);
        SR.start({ lang, interimResults: true, continuous: false, addsPunctuation: true });
      } catch (_) {
        ouverture = 0;
        cleanup();
        if (onError) onError("La reconnaissance vocale n'a pas démarré. Tu peux écrire ta réponse.");
        if (onEnd) onEnd();
      }
    },
    stop() {
      try { SR.stop(); } catch (_) { /* déjà arrêté */ }
    },
  };
}

// Whisper reçoit de l'AAC 16 kHz mono : assez pour la parole, léger à téléverser.
// Options déjà aplaties par plateforme (ce que la couche native attend).
// Sur iOS, 32 kbit/s : en 16 kHz mono, l'encodeur AAC d'Apple refuse tout débit au-dessus de
// 48 kbit/s (mesuré le 26/12/2026 : 48 000 accepté, 56 000 refusé, erreur « !dat »). Avec les
// 64 kbit/s d'origine, l'enregistreur ne se préparait jamais et le micro du serveur répondait
// « Le micro est indisponible » à chaque appui, pour toutes les langues qui passent par lui.
const REC_OPTIONS = Platform.select({
  ios: {
    extension: ".m4a",
    sampleRate: 16000,
    numberOfChannels: 1,
    bitRate: 32000,
    outputFormat: IOSOutputFormat.MPEG4AAC,
    audioQuality: AudioQuality.HIGH,
    linearPCMBitDepth: 16,
    linearPCMIsBigEndian: false,
    linearPCMIsFloat: false,
  },
  android: {
    extension: ".m4a",
    sampleRate: 16000,
    numberOfChannels: 1,
    bitRate: 64000,
    outputFormat: "mpeg4",
    audioEncoder: "aac",
  },
  default: { extension: ".m4a", sampleRate: 16000, numberOfChannels: 1, bitRate: 64000 },
});

// Appuyer-parler-retoucher, comme sur le web : start() enregistre, stop() envoie
// l'audio au serveur vocal, la transcription revient en un seul tour.
function createRemoteRecognizer({ lang, onStart, onInterim, onResult, onError, onEnd }) {
  let recorder = null;
  // `recorder` n'est connu qu'après trois attentes : sans ce témoin, deux appuis rapprochés
  // ouvraient deux enregistreurs, dont le premier n'était jamais arrêté.
  let ouverture = false;

  return {
    async start() {
      if (recorder || ouverture) return;
      ouverture = true;
      try {
        stopSpeaking();
        let perm = null;
        try { perm = await requestRecordingPermissionsAsync(); } catch (_) { /* traité comme un refus */ }
        if (!perm || !perm.granted) {
          if (onError) onError(REC_ERRORS["not-allowed"]);
          return;
        }
        try {
          await reglerSession(true);
          const rec = new AudioModule.AudioRecorder(REC_OPTIONS);
          await rec.prepareToRecordAsync();
          rec.record();
          recorder = rec;
        } catch (_) {
          if (onError) onError(REC_ERRORS["audio-capture"]);
          return;
        }
      } finally {
        ouverture = false;
      }
      if (onStart) onStart();
      if (onInterim) onInterim("parle, puis retouche le micro pour envoyer");
    },

    async stop() {
      const rec = recorder;
      if (!rec) return;
      recorder = null;
      let uri = null;
      try {
        await rec.stop();
        uri = rec.uri;
      } catch (_) { /* enregistrement déjà interrompu */ }
      if (onEnd) onEnd();
      if (!uri) {
        if (onError) onError(REC_ERRORS["audio-capture"]);
        return;
      }
      if (onInterim) onInterim("transcription en cours…");
      let fichier = null;
      try {
        // Le `fetch` d'Expo ne prend pas la forme `{ uri, name, type }` de React Native
        // (« Unsupported FormDataPart implementation ») : il lui faut une pièce qui sache
        // rendre ses octets. Le `File` d'expo-file-system le fait, et porte son nom — sans
        // nom de fichier, le serveur ne reconnaîtrait pas un téléversement.
        fichier = new File(uri);
        const fd = new FormData();
        fd.append("file", fichier);
        fd.append("lang", lang || "");
        const resp = await fetch(remote.url + "/stt", { method: "POST", body: fd });
        if (!resp.ok) throw new Error(`Serveur vocal : erreur ${resp.status}.`);
        const data = await resp.json();
        if (data.text) onResult(data.text);
        else if (onError) onError(REC_ERRORS["no-speech"]);
      } catch (err) {
        if (onError) onError(err.message || "Serveur vocal injoignable.");
      } finally {
        try { (fichier || new File(uri)).delete(); } catch (_) { /* déjà supprimé */ }
      }
    },
  };
}

"""Le serveur vocal répond pendant une transcription (#132). Modèle factice, aucun réseau.

    serveur-vocal/.venv/bin/python -m unittest discover -s tests -p "test_*.py"
"""

import asyncio
import sys
import threading
import time
import unittest
from pathlib import Path
from types import SimpleNamespace

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "serveur-vocal"))
import app as vocal  # noqa: E402

ATTENTE = 3.0  # borne : dans l'ancien code la boucle est arrêtée, le test doit échouer, pas pendre


class ModeleFactice:
    """Comme faster-whisper : `transcribe` rend la main, le calcul se fait en lisant les segments."""

    def __init__(self):
        self.commence, self.libere = threading.Event(), threading.Event()
        self.en_cours = self.max_en_cours = self.appels = 0
        self.verrou = threading.Lock()

    def transcribe(self, audio, language=None, **_):
        def segments():
            with self.verrou:
                self.appels += 1
                self.en_cours += 1
                self.max_en_cours = max(self.max_en_cours, self.en_cours)
            self.commence.set()
            self.libere.wait(ATTENTE)
            time.sleep(0.05)
            yield SimpleNamespace(text=" bon dia ")
            with self.verrou:
                self.en_cours -= 1

        return segments(), SimpleNamespace(language=language, duration=1.234)


async def flux_du_tuteur():
    yield b"data: ok\n\n"


class ServeurVocal(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.modele = ModeleFactice()
        self.ancien = vocal._whisper, vocal._client, vocal.LLM_BASE
        vocal._whisper = self.modele
        vocal.LLM_BASE = "http://passerelle/v1"
        vocal._client = httpx.AsyncClient(
            transport=httpx.MockTransport(
                lambda requete: httpx.Response(200, content=flux_du_tuteur())))
        self.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=vocal.app), base_url="http://vocal")

    async def asyncTearDown(self):
        self.modele.libere.set()
        await self.client.aclose()
        await vocal._client.aclose()
        vocal._whisper, vocal._client, vocal.LLM_BASE = self.ancien

    def stt(self):
        return asyncio.create_task(
            self.client.post("/stt", files={"file": ("a.wav", b"RIFF")}, data={"lang": "ca-ES"}))

    async def attendre_le_debut(self):
        fin = time.monotonic() + ATTENTE
        while not self.modele.commence.is_set() and time.monotonic() < fin:
            await asyncio.sleep(0.01)

    async def test_les_autres_requetes_repondent_pendant_une_transcription(self):
        transcription = self.stt()
        await self.attendre_le_debut()
        sante = await self.client.get("/health")
        tuteur = await self.client.post("/v1/chat/completions", json={"stream": True})
        self.assertFalse(transcription.done(), "la transcription a bloqué les autres requêtes")
        self.assertEqual(self.modele.en_cours, 1)
        self.assertEqual((sante.status_code, tuteur.text), (200, "data: ok\n\n"))

        self.modele.libere.set()
        reponse = await transcription
        self.assertEqual(reponse.json(), {"text": "bon dia", "language": "ca", "duration": 1.23})

    async def test_une_transcription_a_la_fois(self):
        taches = [self.stt() for _ in range(3)]
        await self.attendre_le_debut()
        await asyncio.sleep(0.1)
        self.assertEqual(self.modele.appels, 1)
        self.modele.libere.set()
        reponses = await asyncio.gather(*taches)
        self.assertEqual([r.status_code for r in reponses], [200] * 3)
        self.assertEqual((self.modele.appels, self.modele.max_en_cours), (3, 1))

    async def test_une_erreur_du_modele_libere_le_tour(self):
        def casse(*_, **__):
            raise ValueError("audio illisible")

        vocal._whisper = SimpleNamespace(transcribe=casse)
        with self.assertRaises(ValueError):      # ASGITransport relaie l'exception
            await self.stt()
        vocal._whisper = self.modele
        self.modele.libere.set()
        self.assertEqual((await self.stt()).status_code, 200)

    async def test_fichier_vide(self):
        reponse = await self.client.post("/stt", files={"file": ("a.wav", b"")})
        self.assertEqual(reponse.status_code, 400)


if __name__ == "__main__":
    unittest.main()

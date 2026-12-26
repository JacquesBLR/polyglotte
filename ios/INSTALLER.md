# Installer Polyglotte sur ton iPhone

Il te faut le MacBook Air, ton iPhone, un câble USB, et Tailscale allumé sur l'iPhone.

1. **Branche** l'iPhone au MacBook et déverrouille-le. S'il le demande, touche **Se fier**.
2. Sur le MacBook, dans le Finder : menu **Aller**, **Départ**, dossiers **Developer** puis
   **polyglotte-ios**. Double-clique sur **Installer Polyglotte.command**.
3. Si le Mac demande un mot de passe pour « codesign », tape celui de ta session, puis
   **Toujours autoriser**. Attends « C'est fait » : Polyglotte s'ouvre sur l'iPhone.
4. Touche **Commencer la conversation**, puis le micro : l'iPhone demande deux autorisations
   (reconnaissance vocale, micro). Accepte-les, et parle.

L'ancienne icône ajoutée depuis Safari ne sert plus : supprime-la si tu veux. Ses carnets ne
suivent pas : l'app installée a les siens, vides au départ.

Pour l'iPad : débranche l'iPhone, branche l'iPad, et recommence au geste 2.

## Ensuite

Une nouvelle version de l'app ne s'installe pas toute seule : il faut refaire le geste 2, une
fois que Claude a resynchronisé le dossier. Il est aussi à refaire quand l'application refuse de
s'ouvrir (la signature d'Apple expire au bout d'un an au plus).

## Si ça coince

- Le tuteur ne répond pas : ouvre Tailscale, active-le, et réessaie. Le serveur du projet
  n'est joignable que par lui.
- « Active le mode développeur » : **Réglages**, **Confidentialité et sécurité**,
  **Mode développeur**, redémarre, puis relance le geste 2.
- « Le Mac n'a pas pu signer » : le fichier a été lancé à distance, ou la fenêtre du mot de
  passe a été refusée. Refais le geste 2 toi-même, et tape le mot de passe de ta session.
- Autre arrêt : copie à Claude les lignes affichées.

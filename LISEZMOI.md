# Cours en sourdine pour Mac

Retranscrit tes cours, quelle que soit la plateforme : Zoom, Teams, navigateur (EPI, Moodle…), micro ou fichier audio/vidéo. Le son du cours ne passe pas par tes haut-parleurs, et la reconnaissance vocale tourne sur ton Mac (macOS 26), sans rien envoyer sur Internet.

## Installer

1. Va dans **Releases** (colonne de droite du dépôt), télécharge `Cours-en-sourdine.zip` de la dernière version.
2. Double-clique sur le zip, puis glisse **Cours en sourdine** dans **Applications**.
3. Au premier lancement, macOS indique qu'il ne peut pas vérifier l'app (elle n'est pas signée par Apple). Clique sur **Terminé**, puis ouvre **Réglages Système › Confidentialité et sécurité**, descends jusqu'au message sur « Cours en sourdine » et clique sur **Ouvrir quand même**.
4. Autorise ce que l'app demande : l'enregistrement de l'audio des autres applications, et le micro si tu utilises ce mode.

La première transcription télécharge la langue choisie (une seule fois).

## Utiliser

- **Application** : choisis Zoom, Teams, Firefox… (ou « Tout le son du Mac »). L'application est coupée pour toi et le texte s'écrit en direct.
- **Navigateur intégré** : ouvre ta plateforme (tu restes connecté), lance la vidéo, choisis la vitesse (×1 à ×4) et le moment de départ, puis « Transcrire ».
- **Micro** : pour un cours en présentiel.
- **Fichier** : un fichier audio ou vidéo est transcrit bien plus vite que sa durée.

Toutes les transcriptions sont dans la **bibliothèque** (colonne de gauche) : dossiers, tri, recherche dans le texte, lecteur synchronisé (clique sur un passage pour l'écouter), export en texte ou en sous-titres.

Les données sont rangées dans `~/Library/Application Support/Cours en sourdine`.

## Fabrication

Chaque envoi sur `main` fabrique l'app sur un Mac de GitHub (`.github/workflows/build.yml`), lance deux tests de reconnaissance vocale et publie le zip dans les Releases.

# Plume pour Mac

*(anciennement « Cours en sourdine »)*

Retranscrit tes cours, quelle que soit la plateforme : Zoom, Teams, navigateur (EPI, Moodle…), micro ou fichier audio/vidéo. Le son du cours ne passe pas par tes haut-parleurs. La reconnaissance vocale et l'analyse tournent sur ton Mac (macOS 26), sans rien envoyer sur Internet.

## Installer

1. Va dans **Releases** (colonne de droite du dépôt), télécharge `Plume.zip` de la dernière version.
2. Double-clique sur le zip, puis glisse **Plume** dans **Applications**. Si tu avais « Cours en sourdine », mets-la à la corbeille : Plume retrouve tes cours et tes réglages.
3. Au premier lancement, macOS indique qu'il ne peut pas vérifier l'app (elle n'est pas signée par Apple). Clique sur **Terminé**, puis ouvre **Réglages Système › Confidentialité et sécurité**, descends jusqu'au message sur « Plume » et clique sur **Ouvrir quand même**.
4. Autorise ce que l'app demande : l'audio des autres applications, le micro, les calendriers… selon ce que tu utilises.

## Transcrire (accueil)

Choisis la source avec les icônes en haut :

- **Fichier** : dépose un audio, une vidéo ou un dossier entier (transcrits l'un après l'autre, bien plus vite que leur durée).
- **Micro** : pour un cours en présentiel.
- **Application** : Zoom, Teams, Firefox… L'application est coupée pour toi et le texte s'écrit en direct.
- **Lien** : colle le lien d'un cours. Un fichier ou un flux vidéo est téléchargé et transcrit en quelques minutes ; une page qui demande une connexion (EPI, Moodle…) s'ouvre dans le navigateur intégré, et la transcription démarre dès que tu lances la vidéo.

À la fin, l'app **propose un nom et une matière** (d'après ton emploi du temps, tes matières et le contenu du cours, analysé sur le Mac avec le modèle d'Apple si Apple Intelligence est activée). Tu valides en un clic, tu modifies, ou tu ranges plus tard.

## Mes cours

Rangés par **matière** (couleur, icône, semestre, mots-clés, présentation en liste, cartes ou par séance). Glisse un cours sur une matière pour l'y ranger. La recherche fouille le texte de tous les cours. Un cours s'ouvre avec son lecteur : clique sur un passage pour l'écouter.

## Emploi du temps

Dans **Réglages › Emploi du temps** :

- **Calendriers du Mac** (privé) : utilise les comptes déjà ajoutés au Mac (iCloud, Google, Exchange… dans Réglages Système › Comptes Internet).
- **Google Agenda, Outlook, iCloud, ENT** : colle l'adresse iCal (privée) du calendrier ; les étapes sont indiquées dans l'app.

Chaque créneau est relié à sa transcription ; les créneaux passés sans transcription proposent d'importer l'enregistrement, et les prochains cours peuvent faire l'objet d'un rappel.

## Confidentialité et stockage

- Par défaut, tout reste sur ce Mac (`~/Library/Application Support/Plume` : un dossier par matière et par type, et dans chaque cours l'enregistrement et la transcription).
- **Stockage cloud** (optionnel) : iCloud Drive ou un autre dossier synchronisé (Google Drive, Dropbox, OneDrive…). Les cours peuvent y être **chiffrés** (AES-256) avec un code que tu choisis ; le même code les ouvre sur tes autres Mac. Sans ce code, personne ne peut les relire.
- **Verrou Touch ID** : au lancement et après 5 minutes d'absence.

## Fabrication

Chaque envoi sur `main` fabrique l'app sur un Mac de GitHub (`.github/workflows/build.yml`), lance des auto-tests (reconnaissance vocale, téléchargement, emploi du temps, analyse, chiffrement), fait des captures d'écran et publie le zip dans les Releases.

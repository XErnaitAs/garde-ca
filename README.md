# Garde ça — application Android Flutter

Application personnelle de classement des tickets, factures, garanties, notices et autres justificatifs.

## Principes

- Android uniquement.
- Stockage local : SQLite pour les métadonnées et répertoire privé de l'application pour les fichiers.
- Pas de compte utilisateur, serveur, API distante ni synchronisation cloud.
- OCR embarqué avec Google ML Kit Text Recognition (traitement sur l'appareil).
- Export/import d'une sauvegarde JSON contenant les fichiers encodés en base64.

> Important : l'export de cette première version n'est **pas chiffré**. Le fichier de sauvegarde contient les documents. Conserve-le dans un emplacement sûr. La désinstallation de l'application peut supprimer les données locales ; exporte régulièrement une sauvegarde.

## Fonctions incluses

- Tableau de bord et compteurs par catégorie.
- Ajout par appareil photo, galerie ou import PDF.
- OCR local sur les images, avec texte modifiable.
- Champs nom, catégorie, magasin, montant, date d'achat et durée de garantie.
- Recherche dans le titre, le magasin et le texte OCR.
- Consultation, modification et suppression des documents.
- Export/import de sauvegarde locale.
- Interface Material 3 avec surfaces translucides inspirées du Liquid Glass.

## Compiler avec GitHub Actions

1. Crée un dépôt GitHub et téléverse le contenu de ce dossier à sa racine.
2. Ouvre l'onglet **Actions** et active les workflows si GitHub le demande.
3. Le workflow `Build Android APK` se lance à chaque push sur `main`/`master`, ou manuellement via **Run workflow**.
4. À la fin du workflow, ouvre l'exécution réussie et télécharge l'artifact `garde-ca-release-apk`.
5. Décompresse l'artifact : il contient `app-release.apk`.

Le workflow génère les fichiers de plateforme Android Flutter dans l'environnement GitHub, récupère les dépendances, analyse le projet et compile l'APK release.

## Compiler en local (facultatif)

Avec Flutter stable et Android SDK installés :

```bash
flutter create --platforms=android --org fr.gardeca --project-name garde_ca .
flutter pub get
flutter analyze
flutter build apk --release
```

APK : `build/app/outputs/flutter-apk/app-release.apk`.

## Notes techniques

- Les PDF importés sont conservés localement. L'OCR de cette version traite les images ; le contenu des PDF n'est pas extrait automatiquement.
- Les champs détectés par OCR sont des suggestions : vérifie les dates, montants et noms avant d'enregistrer.
- Les rappels de garantie sont affichés dans le tableau de bord lorsqu'une garantie arrive à échéance dans les 60 jours. Les notifications système automatiques ne sont pas encore incluses dans cette première version.
- Le verrouillage biométrique et le chiffrement local ne sont pas inclus, conformément au choix de stockage local sans verrouillage supplémentaire.

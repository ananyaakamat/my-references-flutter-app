# My References

My References is an Android application for organizing personal references in
user-created categories. Each reference can contain a field name and one or
more values, such as a note, date, contact detail, or web link. Data is stored
locally on the device.

## Features

- **Categories:** Create, edit, duplicate, delete, and reorder categories.
  Categories can have a description, color, and icon.
- **References:** Add, view, edit, duplicate, delete, and search references in
  categories. A reference supports multiple ordered values.
- **Search and filtering:** Search reference names and values across categories
  and filter search results by category.
- **Date interpretation:** Recognized date-like values are interpreted in the
  reference details view.
- **Web links:** Valid `http` and `https` values are styled as links and can be
  opened in an installed app or browser.
- **App access:** Protect access with a PIN and, where supported and enabled,
  biometric authentication.
- **Appearance:** Switch between light and dark themes.
- **Backup and restore:** Create backups manually or configure scheduled
  automatic backups, share backup files, and restore from a selected backup.

## Screens and workflows

- **Security setup and authentication:** Set an access PIN on first use and
  unlock the app with the PIN or enabled biometric authentication.
- **Category Lists (Home):** Browse and manage categories, search references,
  filter results, change the theme, and open Settings or Help.
- **Category management:** Create or edit a category with a name, optional
  description, color, and icon.
- **Reference management:** Open a category to manage its references. Add and
  edit dialogs support multiple values that can be reordered.
- **Reference details:** View saved values and interpreted dates. Valid web
  links can be tapped to open them.
- **Settings:** Change the PIN and open Backup & Restore.
- **Backup & Restore:** Manage manual and scheduled backups, share backup
  files, and restore saved data.
- **Help:** Contextual guidance is available from the relevant screens.

## Technology

- Flutter and Dart
- SQLite through the `sqflite` package
- Flutter Riverpod for application state
- `url_launcher` for opening web links
- Workmanager for scheduled background work
- `path_provider`, `file_picker`, and `share_plus` for backup file handling
- Android application ID: `com.example.myrecords.my_records`

The package name is retained for compatibility with existing installations.

## Local database and backups

The app opens a local SQLite database named `my_records.db` using `sqflite`.
The current schema is version 3. The schema defines `folders` and `records`
tables used by the current category and reference workflows, as well as
`certificates`, `documents`, `education`, and `personal_info` tables.

There is no cloud synchronization. Backups are complete, unencrypted copies of
the SQLite database, including all tables, records, and fields. They keep the
`.db.enc` filename extension for compatibility and are saved under
`Downloads/my_references` on Android. The app supports manual backups and
daily or weekly automatic backup settings, retaining up to three recent valid
SQLite backups.

These database files can be transferred and restored on another device or
Android profile without a password. They are not encrypted; anyone with access
to a backup file can read its contents. Store and share backup files carefully.

To create one, open **Settings > Backup & Restore** and tap **Create Backup**.
To restore it on another device or profile, copy the file into that device's
`Downloads/my_references` folder, refresh the backup list, select the file, and
confirm the restore. The app checks the SQLite file integrity and required
tables before replacing the current database.

**Restore replaces the current local database.** Create a backup first if you
need to preserve the current data. Backups made using older encrypted formats
are not supported or listed for restore; those files are left untouched.

## Project structure

```text
android/                         Android application and build configuration
app_icon2.png                    App icon source image
lib/
  core/
    database/                    SQLite schema and database access
    services/                    Backup and security services
    utils/                       Shared utilities, including URL handling
  features/
    folders/                     Category models, provider, and editor
    home/                        Home, settings entry point, backup UI
    records/                     Reference models, provider, and screens
    security/                    PIN and biometric access flows
  main.dart                      Application entry point and theme setup
test/                            Flutter tests
pubspec.yaml                     Dependencies and Dart SDK constraint
pubspec.lock                    Locked dependency versions
```

## Prerequisites

- Flutter SDK with Dart SDK `^3.5.3` (as declared in `pubspec.yaml`)
- Android SDK and Android build tools; the project compiles with API 35 and
  declares Android minimum SDK 23
- Android Studio or VS Code with Flutter/Dart support
- An Android emulator or device for running the application

## Clone and run

After the public repository is available, replace `<your-github-username>` with
its owner:

```bash
git clone https://github.com/<your-github-username>/my-references-flutter-app.git
cd my-references-flutter-app
flutter pub get
flutter run
```

On first launch, follow the in-app security setup to create a PIN. Biometric
authentication is optional and depends on device support and user settings.

## Development commands

```bash
# Fetch packages
flutter pub get

# Run static analysis and tests
flutter analyze
flutter test

# Build an Android release APK
flutter build apk --release --no-tree-shake-icons
```

`--no-tree-shake-icons` is required because category icons are reconstructed
from their stored icon code points at runtime. Flutter writes the APK under
`build/app/outputs/flutter-apk/`.

## Notes and limitations

- The current application is focused on Android and local data storage.
- URL activation is limited to valid HTTP and HTTPS web URLs.
- Only valid SQLite database backups are offered for restore. Older encrypted
  backup files are not supported and are left untouched.
- The main screens focus on categories and references. The full database
  backup also includes other schema tables, such as certificates, documents,
  education, and personal information.
- Restoring a backup replaces the categories and references currently stored
  by the app.

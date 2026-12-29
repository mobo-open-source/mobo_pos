# Changelog

## 1.0.5

### Added
- Sign-in on Odoo servers that hide their database list.
- A dialog that says when a new version of the app is available. On iOS it opens
  the App Store page.

### Changed
- Android and iOS are built from the same code.
- The welcome slides show iPhone pictures on iOS and Android ones on Android.
- Unused code was removed, and classes are described with doc comments.

### Fixed
- A server or database that is only down for a while no longer signs the user out.
- The app follows the session when Odoo 19 and 20 replace its id.
- A server that never answers no longer holds up the start of the app.

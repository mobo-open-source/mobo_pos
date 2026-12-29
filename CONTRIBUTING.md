# Contributing

Thank you for helping to improve Mobo POS.

## Reporting a bug

Open an issue with the steps to reproduce it, the app version, the phone and the
Odoo version. Remove server addresses, logins and customer data from
screenshots. Report security problems privately instead: see
[SECURITY.md](SECURITY.md).

## Making a change

1. Fork the repository and create a branch from `main`.
2. Set the project up as described in the [README](README.md).
3. Make the change, with a test for it under `test/`.
4. Run these checks:

   ```bash
   flutter analyze
   flutter test
   ```
5. Open a pull request that says what changed and why.

## Code style

- `flutter analyze` must report no errors.
- Android and iOS share the code in `lib/`. Use `Platform.isIOS` only where the two
  really have to differ.
- Describe classes and non-obvious methods with `///` comments. Do not leave
  `print`, `debugPrint` or `log` calls in the code.
- When an error is deliberately ignored, say why in the `catch` block.
- Never commit signing keys, passwords, API keys or build files.

By contributing you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE).

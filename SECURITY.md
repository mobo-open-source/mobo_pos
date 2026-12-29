# Security policy

## Reporting a vulnerability

Please do not open a public issue. Email **mobo@cybrosys.com** with a
description, the steps to reproduce it and the app version.

## Supported versions

Security fixes are made for the latest released version.

## Good to know

- Passwords and Odoo session ids are kept in the platform's secure storage
  (Android Keystore, iOS Keychain).
- A server certificate the device does not trust is refused.
- `http://` is only accepted for servers on the user's own network, and the
  sign-in screen warns that the password is then sent unencrypted. Servers on
  the internet need `https://`.

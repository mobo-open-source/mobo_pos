# Signing a release build for Android

A release build stops with a message until it has a signing key. Debug builds
(`flutter run`) don't need one.

## On your own computer

1. Create a key, if you have none:

   ```bash
   keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias key0
   ```

2. Copy `android/key.properties.example` to `android/key.properties` and fill it in.
   A relative `storeFile` is looked up in the `android/` folder.
3. Run `flutter build appbundle --release`.

Git ignores the key and `key.properties`. Never commit them, and keep a backup:
an app on the Play Store can only be updated with its own key.

## On a build server

Set these environment variables instead of creating `key.properties`:

| Variable | Value |
|---|---|
| `MOBO_KEYSTORE_PATH` | Path of the key file |
| `MOBO_KEYSTORE_PASSWORD` | Password of the key file |
| `MOBO_KEY_ALIAS` | Alias of the key |
| `MOBO_KEY_PASSWORD` | Password of the key |

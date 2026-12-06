/// ONE set of flutter_secure_storage options for the whole app.
///
/// WHY THIS IS NOT A STYLE POINT. On Android, flutter_secure_storage 9 keeps
/// both of its modes in the same preferences file, and every call made with
/// `encryptedSharedPreferences: true` first MIGRATES every value written in
/// the default mode into EncryptedSharedPreferences and deletes the original.
/// `Session` has always used encrypted mode; `OfflineStore` used the default.
/// So every launch, the session's first read moved the offline payload key out
/// from under the store, the store's default-mode read then found nothing and
/// generated a NEW key — and everything sealed under the old one (the cache,
/// and the queue of work done offline) stopped opening. Reading with these
/// options finds the key wherever it is, because that same migration runs
/// first.
///
/// iOS ignores accessibility when reading, so changing it loses nothing there;
/// `first_unlock` (rather than the default `unlocked`) is what lets a backup or
/// sync running in the background, with the phone locked, still read its keys.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const kSecureAndroidOptions = AndroidOptions(encryptedSharedPreferences: true);

// first_unlock and not first_unlock_this_device_only: a background task can
// run while the phone is locked, and a key the OS refuses to hand over then
// would make every scheduled run fail with a credential error the person
// never caused.
const kSecureIOSOptions =
    IOSOptions(accessibility: KeychainAccessibility.first_unlock);

const kSecureStorage = FlutterSecureStorage(
  aOptions: kSecureAndroidOptions,
  iOptions: kSecureIOSOptions,
);

/// What OfflineStore used before the options were unified — default mode on
/// both platforms. Read from only as a fallback, never written.
const kLegacyAndroidOptions = AndroidOptions();
const kLegacyIOSOptions = IOSOptions();

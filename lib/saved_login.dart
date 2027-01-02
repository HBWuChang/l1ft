import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef SavedLogin = ({String email, String password});

extension type _EncryptedLogin._(JSObject _) implements JSObject {
  external factory _EncryptedLogin({
    required web.CryptoKey key,
    required JSUint8Array iv,
    required JSArrayBuffer ciphertext,
  });

  external web.CryptoKey get key;
  external JSUint8Array get iv;
  external JSArrayBuffer get ciphertext;
}

/// A single browser-local record. Same-origin code can use the key, so only
/// enable this on a trusted browser profile. No session or OTP is stored.
class SavedLoginStore {
  const SavedLoginStore();

  static const _store = 'login';

  Future<JSAny?> _access(
    String mode,
    web.IDBRequest Function(web.IDBObjectStore) operation,
  ) async {
    final open = web.window.indexedDB.open('l1ft.savedLogin', 1);
    final opened = Completer<web.IDBDatabase>();
    open.onupgradeneeded = ((web.Event _) {
      (open.result as web.IDBDatabase).createObjectStore(_store);
    }).toJS;
    open.onsuccess = ((web.Event _) {
      opened.complete(open.result as web.IDBDatabase);
    }).toJS;
    open.onerror = ((web.Event _) {
      opened.completeError(StateError('Login storage unavailable'));
    }).toJS;
    final db = await opened.future;
    try {
      final tx = db.transaction(_store.toJS, mode);
      final request = operation(tx.objectStore(_store));
      final done = Completer<JSAny?>();
      // A successful request alone doesn't guarantee the write was committed.
      tx.oncomplete = ((web.Event _) => done.complete(request.result)).toJS;
      tx.onabort = ((web.Event _) {
        done.completeError(StateError('Login transaction aborted'));
      }).toJS;
      return await done.future;
    } finally {
      db.close();
    }
  }

  Future<SavedLogin?> read() async {
    final value = await _access('readonly', (store) => store.get(1.toJS));
    if (value == null) return null;
    final record = value as _EncryptedLogin;
    final data = await web.window.crypto.subtle
        .decrypt(
          {'name': 'AES-GCM', 'iv': record.iv}.jsify()!,
          record.key,
          record.ciphertext,
        )
        .toDart;
    final fields =
        jsonDecode(utf8.decode((data as JSArrayBuffer).toDart.asUint8List()))
            as List;
    return (email: fields[0] as String, password: fields[1] as String);
  }

  Future<void> save(SavedLogin login) async {
    final crypto = web.window.crypto;
    final key =
        await crypto.subtle
                .generateKey(
                  {'name': 'AES-GCM', 'length': 256}.jsify()!,
                  false,
                  ['encrypt'.toJS, 'decrypt'.toJS].toJS,
                )
                .toDart
            as web.CryptoKey;
    final iv = Uint8List(12).toJS;
    crypto.getRandomValues(iv);
    final data = utf8.encode(jsonEncode([login.email, login.password]));
    final ciphertext =
        await crypto.subtle
                .encrypt({'name': 'AES-GCM', 'iv': iv}.jsify()!, key, data.toJS)
                .toDart
            as JSArrayBuffer;
    final record = _EncryptedLogin(key: key, iv: iv, ciphertext: ciphertext);
    await _access('readwrite', (store) => store.put(record, 1.toJS));
  }

  Future<void> clear() async {
    await _access('readwrite', (store) => store.delete(1.toJS));
  }
}

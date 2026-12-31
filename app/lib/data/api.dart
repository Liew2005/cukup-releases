import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/config.dart';

class AuthStore {
  final _storage = const FlutterSecureStorage();
  String? _token;
  bool _loaded = false;

  /// The saved sign-in, or null. One that cannot be read (its key stays behind on the old phone) counts as none,
  /// so the app goes to the sign-in page instead of waiting forever.
  Future<String?> load() async {
    if (!_loaded) {
      try {
        _token = await _storage.read(key: 'token');
      } catch (_) {
        _token = null;
        try {
          await _storage.deleteAll();
        } catch (_) {}
      }
      _loaded = true;
    }
    return _token;
  }

  String? get token => _token;

  Future<void> save(String token) async {
    _token = token;
    _loaded = true;
    await _storage.write(key: 'token', value: token);
  }

  Future<void> clear() async {
    _token = null;
    _loaded = true;
    await _storage.delete(key: 'token');
  }
}

class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);
  final int status; // 0 = no connection
  final String code;
  final String message;
  bool get isNetwork => status == 0 || status >= 500;

  /// The change itself is fine and the server cannot take it right now: too busy, a daily limit, or a security check in front of it.
  bool get isTemporary => isNetwork || status == 403 || status == 408 || status == 429;
  @override
  String toString() => 'ApiException($status, $code, $message)';
}

class ApiClient {
  ApiClient(this._auth, {required this.onUnauthorized}) {
    _dio = Dio(BaseOptions(baseUrl: kIsWeb ? Uri.base.origin : apiBase, /* the website is served by the same Worker */ connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 30), validateStatus: (_) => true));
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      final t = _auth.token;
      if (t != null) o.headers['Authorization'] = 'Bearer $t';
      h.next(o);
    }, onResponse: (r, h) {
      // The server renews a sign-in that is in regular use. Only for the one still in use here: not after signing out.
      final fresh = r.headers.value('x-new-token');
      if (fresh != null && _auth.token != null && r.requestOptions.headers['Authorization'] == 'Bearer ${_auth.token}') _auth.save(fresh).catchError((_) {});
      h.next(r);
    }));
  }

  final AuthStore _auth;
  final void Function() onUnauthorized;
  late final Dio _dio;

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, dynamic>? query, bool auth = true}) async {
    final Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(path, data: body, queryParameters: query, options: Options(method: method, responseType: ResponseType.json));
    } on DioException catch (e) {
      throw ApiException(0, 'network', e.message ?? 'No connection');
    }
    final status = res.statusCode ?? 0;
    if (status >= 200 && status < 300) return res.data;
    final data = res.data;
    final code = data is Map && data['error'] is String ? data['error'] as String : 'http_$status';
    final msg = data is Map && data['message'] is String ? data['message'] as String : 'Request failed ($status)';
    if (status == 401 && auth) onUnauthorized();
    throw ApiException(status, code, msg);
  }

  Future<String> login(String password, {String? code}) async {
    final data = await _send('POST', '/auth/login', body: {'password': password, if (code != null && code.isNotEmpty) 'code': code}, auth: false);
    return (data as Map)['token'] as String;
  }

  /// Whether the server asks for a 6-digit code at sign-in. Null when it cannot be reached.
  Future<bool?> totpRequired() async {
    try {
      final d = await _send('GET', '/auth/config', auth: false);
      return d is Map && d['totp'] == true;
    } catch (_) {
      return null;
    }
  }

  /// How much room the receipt photos take on the server.
  Future<({int count, int bytes, int limit})> photoUsage() async {
    final d = (await _send('GET', '/photos/usage')) as Map;
    return (count: d['count'] as int, bytes: d['bytes'] as int, limit: d['limit_bytes'] as int);
  }

  /// The entries that have a receipt photo on the server. Null when the server is from before this route.
  Future<Set<String>?> photoIds() async {
    try {
      return {for (final id in ((await _send('GET', '/photos/ids')) as Map)['ids'] as List) '$id'};
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Everything a sync fetches, in one answer. Null when the server is from before this route: ask one by one.
  Future<Map<String, dynamic>?> syncAll({String? since, String? ledgerAt}) async {
    try {
      return Map<String, dynamic>.from((await _send('GET', '/sync', query: {'updated_since': ?since, 'ledger_at': ?ledgerAt})) as Map);
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<List<dynamic>> categories() async => ((await _send('GET', '/categories')) as Map)['categories'] as List<dynamic>;
  Future<Map<String, dynamic>> settings() async => Map<String, dynamic>.from(((await _send('GET', '/settings')) as Map)['settings'] as Map);
  Future<List<dynamic>> transactionsSince(String? since) async {
    final data = await _send('GET', '/transactions', query: {'include_deleted': '1', 'limit': '5000', 'updated_since': ?since});
    return (data as Map)['transactions'] as List<dynamic>;
  }

  /// The friends ledger: `{doc, updated_at}`, both null when the server has none yet.
  Future<Map<String, dynamic>> ledger() async => Map<String, dynamic>.from((await _send('GET', '/ledger')) as Map);

  /// [onTopOf]: the time of the server copy this one was made from, null when there was none.
  /// `{stored: true}`, or `{stored: false, doc, updated_at}` when the server has another copy by now.
  Future<Map<String, dynamic>> putLedger(String doc, String updatedAt, {String? onTopOf}) async =>
      Map<String, dynamic>.from((await _send('PUT', '/ledger', body: {'doc': doc, 'updated_at': updatedAt, 'on_top_of': onTopOf})) as Map);

  /// App state that is not an entry (goal, sweeps, shop rules, cards, switches): `{doc, updated_at}`, both null when the server has none.
  Future<Map<String, dynamic>> appState() async => Map<String, dynamic>.from((await _send('GET', '/state')) as Map);
  Future<void> putAppState(String doc, String updatedAt) => _send('PUT', '/state', body: {'doc': doc, 'updated_at': updatedAt});

  Future<void> putSetting(String key, String value) async {
    await _send('PUT', '/settings/$key', body: {'value': value});
  }

  Future<List<dynamic>> bills() async => ((await _send('GET', '/bills')) as Map)['bills'] as List<dynamic>;
  Future<List<dynamic>> paymentMethods() async => ((await _send('GET', '/payment-methods')) as Map)['payment_methods'] as List<dynamic>;
  Future<void> addPaymentMethod(Map<String, dynamic> body) => _send('POST', '/payment-methods', body: body);

  /// Returns the time the server put on the account's entries when it got a new name, else null.
  Future<String?> putPaymentMethod(int id, Map<String, dynamic> body) async => ((await _send('PUT', '/payment-methods/$id', body: body)) as Map)['renamed_at'] as String?;
  Future<void> deletePaymentMethod(int id) => _send('DELETE', '/payment-methods/$id');
  /// Returns the new category's id.
  Future<int> addCategory(String name, String kind, bool capDefault) async =>
      (((await _send('POST', '/categories', body: {'name': name, 'kind': kind, 'cap_default': capDefault})) as Map)['category'] as Map)['id'] as int;
  Future<void> putCategory(int id, Map<String, dynamic> body) => _send('PUT', '/categories/$id', body: body);
  Future<void> deleteCategory(int id) => _send('DELETE', '/categories/$id');

  // ---- receipt photos (raw JPEG, not JSON) ----
  Future<Response<List<int>>> _bytes(String method, String path, {List<int>? body}) async {
    try {
      return await _dio.request<List<int>>(path,
          data: body == null ? null : Stream.fromIterable([body]),
          options: Options(method: method, responseType: ResponseType.bytes, headers: body == null ? null : {'Content-Type': 'image/jpeg', 'Content-Length': body.length}));
    } on DioException catch (e) {
      throw ApiException(0, 'network', e.message ?? 'No connection');
    }
  }

  void _check(Response<dynamic> res) {
    final status = res.statusCode ?? 0;
    if (status >= 200 && status < 300) return;
    if (status == 401) onUnauthorized();
    throw ApiException(status, 'http_$status', 'Request failed ($status)');
  }

  Future<void> putReceipt(String txnId, List<int> jpeg) async => _check(await _bytes('PUT', '/transactions/$txnId/receipt', body: jpeg));

  /// The entry's photo, or null when it has none.
  Future<List<int>?> receipt(String txnId) async {
    final res = await _bytes('GET', '/transactions/$txnId/receipt');
    if (res.statusCode == 404) return null;
    _check(res);
    return res.data;
  }

  Future<void> deleteReceipt(String txnId) async {
    final res = await _bytes('DELETE', '/transactions/$txnId/receipt');
    if (res.statusCode == 404) return;
    _check(res);
  }
  Future<void> putBill(String id, Map<String, dynamic> body) => _send('PUT', '/bills/$id', body: body);
  Future<void> deleteBill(String id) async {
    try {
      await _send('DELETE', '/bills/$id');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }

  Future<List<dynamic>> recurring() async => ((await _send('GET', '/recurring')) as Map)['recurring'] as List<dynamic>;
  Future<void> putRecurring(String id, Map<String, dynamic> body) => _send('PUT', '/recurring/$id', body: body);
  Future<void> deleteRecurring(String id) async {
    try {
      await _send('DELETE', '/recurring/$id');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }

  /// [order]: the text is from a screenshot of an order or payment page, not from a paper receipt.
  Future<Map<String, dynamic>> parseReceipt(String text, {bool order = false}) async =>
      Map<String, dynamic>.from((await _send('POST', '/parse-receipt', body: {'text': text, if (order) 'kind': 'order'})) as Map);

  Future<void> putTransaction(String id, Map<String, dynamic> body) => _send('PUT', '/transactions/$id', body: body);

  /// A 404 means the server never had it, which is the same end state as deleted.
  Future<void> deleteTransaction(String id) async {
    try {
      await _send('DELETE', '/transactions/$id');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}



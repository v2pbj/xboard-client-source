import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/direct_http.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A fork ships the same sources to every panel, so the address is supplied at
/// build time (`--dart-define=PANEL_BASE_URL=https://...`) and stays editable
/// in the account page for a build that does not set it.
const _panelBaseUrlDefine = String.fromEnvironment('PANEL_BASE_URL');

const _tokenKey = 'panel_account_token';
const _baseUrlKey = 'panel_account_base_url';
const _emailKey = 'panel_account_email';
const _brandZhKey = 'panel_account_brand_zh';
const _brandEnKey = 'panel_account_brand_en';

const _loginPath = '/api/v1/passport/auth/login';
const _userInfoPath = '/api/v1/user/info';
const _subscribePath = '/api/v1/user/getSubscribe';
const _renewPath = '/#/plan';

// The front page outlives a panel rename, so it publishes the panel address.
const _endpointSeeds = ['https://f.xycould.top', 'https://app.xycould.top'];
const _endpointPath = '/client-endpoint.json';

@immutable
class PanelAccountState {
  const PanelAccountState({
    this.baseUrl = _panelBaseUrlDefine,
    this.brandZh = appNameZh,
    this.brandEn = appName,
    this.token = '',
    this.email = '',
    this.subscribeUrl = '',
    this.planName = '',
    this.expiredAt = 0,
    this.transferEnable = 0,
    this.upload = 0,
    this.download = 0,
    this.isLoading = false,
  });

  final String baseUrl;
  final String brandZh;
  final String brandEn;
  final String token;
  final String email;
  final String subscribeUrl;
  final String planName;
  final int expiredAt;
  final int transferEnable;
  final int upload;
  final int download;
  final bool isLoading;

  bool get isLoggedIn => token.isNotEmpty;

  int get used => upload + download;

  String get renewUrl => baseUrl.isEmpty ? '' : '$baseUrl$_renewPath';

  PanelAccountState copyWith({
    String? baseUrl,
    String? brandZh,
    String? brandEn,
    String? token,
    String? email,
    String? subscribeUrl,
    String? planName,
    int? expiredAt,
    int? transferEnable,
    int? upload,
    int? download,
    bool? isLoading,
  }) {
    return PanelAccountState(
      baseUrl: baseUrl ?? this.baseUrl,
      brandZh: brandZh ?? this.brandZh,
      brandEn: brandEn ?? this.brandEn,
      token: token ?? this.token,
      email: email ?? this.email,
      subscribeUrl: subscribeUrl ?? this.subscribeUrl,
      planName: planName ?? this.planName,
      expiredAt: expiredAt ?? this.expiredAt,
      transferEnable: transferEnable ?? this.transferEnable,
      upload: upload ?? this.upload,
      download: download ?? this.download,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

final panelAccountProvider =
    NotifierProvider<PanelAccountNotifier, PanelAccountState>(
      PanelAccountNotifier.new,
    );

class PanelAccountNotifier extends Notifier<PanelAccountState> {
  /// A test supplies its own client; the app gets the timeouts the panel needs.
  PanelAccountNotifier({Dio? dio}) : _dio = dio ?? createDirectDio();

  final Dio _dio;

  late final Future<void> _restored;
  bool _discoverInFlight = false;
  bool _migrationPromptOpen = false;

  late final Dio _probeDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      sendTimeout: const Duration(seconds: 2),
      receiveTimeout: const Duration(seconds: 2),
    ),
  )..httpClientAdapter = _dio.httpClientAdapter;

  @override
  PanelAccountState build() {
    _restored = _restore();
    return const PanelAccountState();
  }

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    if (!ref.mounted) return;
    final token = preferences.getString(_tokenKey) ?? '';
    final baseUrl = preferences.getString(_baseUrlKey) ?? _panelBaseUrlDefine;
    final email = preferences.getString(_emailKey) ?? '';
    state = state.copyWith(
      baseUrl: baseUrl,
      token: token,
      email: email,
      brandZh: preferences.getString(_brandZhKey) ?? appNameZh,
      brandEn: preferences.getString(_brandEnKey) ?? appName,
    );
    if (token.isEmpty) return;
    try {
      await refresh();
      await importProfile(createIfMissing: false, showLoading: false);
    } on Exception {
      // A token the panel no longer accepts must not fail the launch path.
    }
  }

  Future<void> _persist() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_tokenKey, state.token);
    await preferences.setString(_baseUrlKey, state.baseUrl);
    await preferences.setString(_emailKey, state.email);
  }

  Future<void> login({
    required String baseUrl,
    required String email,
    required String password,
  }) async {
    final base = _normalizeBaseUrl(baseUrl);
    if (base.isEmpty) {
      throw MessageException(currentAppLocalizations.panelBaseUrlRequired);
    }
    state = state.copyWith(isLoading: true);
    final candidates = <String>[base];
    final endpoints = <String>[];
    for (final candidate in candidates) {
      final normalized = _normalizeBaseUrl(candidate);
      final uri = Uri.tryParse(normalized);
      if (normalized.isNotEmpty &&
          uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isNotEmpty == false &&
          !endpoints.contains(normalized)) {
        endpoints.add(normalized);
      }
    }
    DioException? lastError;
    for (final endpoint in endpoints) {
      try {
        final response = await _dio.post<dynamic>(
          '$endpoint$_loginPath',
          data: {'email': email.trim(), 'password': password},
        );
        final data = _dataOf(response.data);
        final token = '${data['auth_data'] ?? data['token'] ?? ''}';
        if (token.isEmpty) {
          state = state.copyWith(isLoading: false);
          throw MessageException(currentAppLocalizations.panelLoginNoToken);
        }
        if (!ref.mounted) return;
        state = state.copyWith(
          baseUrl: endpoint,
          email: email.trim(),
          token: token,
          isLoading: false,
        );
        await _persist();
        await refresh();
        return;
      } on DioException catch (error) {
        lastError = error;
        final status = error.response?.statusCode ?? 0;
        if (status != 0 &&
            status != 404 &&
            status != 502 &&
            status != 503 &&
            status != 504) {
          break;
        }
      }
    }
    state = state.copyWith(isLoading: false);
    if (lastError != null) throw MessageException(_messageOf(lastError));
    throw MessageException(currentAppLocalizations.panelBaseUrlRequired);
  }

  Future<void> refresh() async {
    if (state.token.isEmpty) return;
    state = state.copyWith(isLoading: true);
    DioException? lastError;
    for (final base in _accountCandidates()) {
      try {
        final info = await _getWithRetry('$base$_userInfoPath');
        if (!ref.mounted) return;
        _applyUserInfo(_dataOf(info.data));
        final response = await _getWithRetry('$base$_subscribePath');
        if (!ref.mounted) return;
        _applySubscribe(_dataOf(response.data));
        if (base != state.baseUrl) {
          state = state.copyWith(baseUrl: base);
          await _persist();
        }
        state = state.copyWith(isLoading: false);
        return;
      } on DioException catch (error) {
        if (error.response?.statusCode == 401) {
          if (ref.mounted) {
            state = state.copyWith(isLoading: false);
          }
          throw MessageException(_messageOf(error));
        }
        lastError = error;
      }
    }
    if (ref.mounted) {
      state = state.copyWith(isLoading: false);
    }
    if (lastError != null) {
      throw MessageException(_messageOf(lastError));
    }
  }

  List<String> _accountCandidates() {
    final candidates = <String>[];
    final seen = <String>{};
    void add(String value) {
      final normalized = _normalizeBaseUrl(value);
      final uri = Uri.tryParse(normalized);
      if (normalized.isEmpty ||
          uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        return;
      }
      if (seen.add(normalized)) candidates.add(normalized);
    }

    add(state.baseUrl);
    for (final value in ref.read(clientNoticeProvider).panelUrls) {
      add(value);
    }
    add('https://p.xybear.top');
    add('https://c.xycould.top');
    return candidates;
  }

  Future<Response<dynamic>> _getWithRetry(String url) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _dio.get<dynamic>(
          url,
          options: Options(headers: {'Authorization': state.token}),
        );
      } on DioException catch (error) {
        if (attempt >= 1 || !_isRetryable(error)) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  bool _isRetryable(DioException error) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError => true,
      DioExceptionType.badResponse => (error.response?.statusCode ?? 0) >= 500,
      _ => false,
    };
  }

  void _applyUserInfo(Map<String, dynamic> data) {
    final email = '${data['email'] ?? ''}'.trim();
    state = state.copyWith(
      email: email.isEmpty ? state.email : email,
      transferEnable: data.containsKey('transfer_enable')
          ? _intOf(data['transfer_enable'])
          : state.transferEnable,
      expiredAt: data.containsKey('expired_at')
          ? _intOf(data['expired_at'])
          : state.expiredAt,
    );
  }

  void _applySubscribe(Map<String, dynamic> data) {
    final email = '${data['email'] ?? ''}'.trim();
    final planName = _planNameOf(data);
    state = state.copyWith(
      email: email.isEmpty ? state.email : email,
      subscribeUrl: '${data['subscribe_url'] ?? ''}',
      planName: planName.isEmpty ? state.planName : planName,
      transferEnable: _intOf(data['transfer_enable']),
      upload: _intOf(data['u']),
      download: _intOf(data['d']),
      expiredAt: _intOf(data['expired_at']),
    );
  }

  /// The front page carries both the panel address and the brand, so a panel
  /// A front page may announce a new address, but the client never moves the
  /// account API silently: the user must enter/confirm a host explicitly.
  bool beginMigrationPrompt() {
    if (_migrationPromptOpen) return false;
    _migrationPromptOpen = true;
    return true;
  }

  void endMigrationPrompt() {
    _migrationPromptOpen = false;
  }

  Future<String?> syncBaseUrl() async {
    if (_migrationPromptOpen || _discoverInFlight) return null;
    _discoverInFlight = true;
    try {
      return await _discoverBaseUrl();
    } finally {
      _discoverInFlight = false;
    }
  }

  Future<String?> _discoverBaseUrl() async {
    await _restored;
    final preferences = await SharedPreferences.getInstance();
    final current = _normalizeBaseUrl(state.baseUrl);
    final dynamic body;
    try {
      Response<dynamic>? response;
      for (final seed in _endpointSeeds) {
        try {
          response = await _dio.get<dynamic>(
            '$seed$_endpointPath',
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: const Duration(seconds: 8),
            ),
          );
          break;
        } on DioException {
          continue;
        }
      }
      if (response == null) return null;
      body = response.data;
    } on DioException {
      return null;
    }
    if (!ref.mounted) return null;
    final data = _dataOf(body);
    final rawPanel = '${data['panel_base_url'] ?? ''}'.trim();
    final candidate = _normalizeBaseUrl(rawPanel);
    final uri = Uri.tryParse(candidate);
    final isUsable =
        uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
    if (!isUsable) return null;
    final verified = await verifyEndpointManifest(
      panelBaseUrl: rawPanel,
      latestBuild: '${data['latest_build'] ?? ''}'.trim(),
      downloadUrl: '${data['download_url'] ?? ''}'.trim(),
      homeUrl: '${data['home_url'] ?? ''}'.trim(),
      signature: '${data['signature'] ?? ''}'.trim(),
      alg: '${data['sig_alg'] ?? ''}'.trim(),
      publicKey: updatePublicKeyDefault,
    );
    if (!verified) return null;
    var brandZh = state.brandZh;
    var brandEn = state.brandEn;
    final brand = data['brand'];
    if (brand is Map) {
      final zh = '${brand['zh'] ?? ''}'.trim();
      final en = '${brand['en'] ?? ''}'.trim();
      if (zh.isNotEmpty) brandZh = zh;
      if (en.isNotEmpty) brandEn = en;
    }
    if (brandZh != state.brandZh || brandEn != state.brandEn) {
      state = state.copyWith(brandZh: brandZh, brandEn: brandEn);
      await preferences.setString(_brandZhKey, brandZh);
      await preferences.setString(_brandEnKey, brandEn);
    }
    return candidate == current ? null : candidate;
  }

  Future<void> switchBaseUrl(String value) async {
    final candidate = _normalizeBaseUrl(value);
    final uri = Uri.tryParse(candidate);
    if (candidate.isEmpty ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw MessageException(currentAppLocalizations.panelBaseUrlRequired);
    }
    if (candidate == state.baseUrl) return;
    final previous = state.baseUrl;
    state = state.copyWith(baseUrl: candidate);
    try {
      if (state.token.isNotEmpty) {
        await refresh();
        try {
          await importProfile(createIfMissing: false, showLoading: false);
        } on Exception {
          // The address switch itself is still valid when a profile update
          // fails; the next refresh retries it.
        }
      }
      await _persist();
    } on Exception {
      state = state.copyWith(baseUrl: previous);
      await _persist();
      rethrow;
    }
  }

  List<String> _mirrorCandidates(String url) {
    final base = Uri.tryParse(url);
    if (base == null) return [url];
    final candidates = <String>[];
    final seen = <String>{};
    for (final mirror in ref.read(clientNoticeProvider).subscribeMirrors) {
      final origin = Uri.tryParse(mirror);
      if (origin == null || origin.host.isEmpty) continue;
      final candidate = base
          .replace(
            scheme: origin.scheme,
            host: origin.host,
            port: origin.port == 443 ? null : origin.port,
          )
          .toString();
      if (seen.add(candidate)) candidates.add(candidate);
    }
    return candidates.isEmpty ? [url] : candidates;
  }

  bool _isProbeResponse(Response<dynamic> response) {
    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    return !contentType.startsWith('text/html');
  }

  Future<Duration?> _measure(String url) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _probeDio.head<dynamic>(
        url,
        options: Options(
          followRedirects: true,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
      );
      if (!_isProbeResponse(response)) return null;
      return stopwatch.elapsed;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status != 405 && status != 501) return null;
    }
    // A proxy or origin may reject HEAD; fall back to a normal subscription
    // request so those mirrors can still be compared.
    try {
      final response = await _probeDio.get<dynamic>(
        url,
        options: Options(
          followRedirects: true,
          responseType: ResponseType.bytes,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
      );
      if (!_isProbeResponse(response)) return null;
      return stopwatch.elapsed;
    } on DioException {
      return null;
    }
  }

  Future<String> _fastestSubscribeUrl(String url) async {
    final candidates = _mirrorCandidates(url);
    if (candidates.length == 1) {
      if (candidates.single == url) return url;
      final measured = await _measure(candidates.single);
      return measured == null ? url : candidates.single;
    }
    final elapsed = await Future.wait([
      for (final candidate in candidates) _measure(candidate),
    ]);
    var best = url;
    Duration? bestElapsed;
    for (var index = 0; index < candidates.length; index++) {
      final measured = elapsed[index];
      if (measured == null) continue;
      if (bestElapsed == null || measured < bestElapsed) {
        best = candidates[index];
        bestElapsed = measured;
      }
    }
    return best;
  }

  /// Importing twice must not leave two profiles behind: the panel hands out
  /// the same subscription every time, so an import updates the profile an
  /// earlier import created, and removes copies left by a build that did not
  /// keep track of it (an older build asked for the `clash` template).
  Future<void> importProfile({
    String? label,
    bool createIfMissing = true,
    bool showLoading = true,
  }) async {
    final subscribeUrl = state.subscribeUrl;
    if (subscribeUrl.isEmpty) {
      throw MessageException(currentAppLocalizations.panelNoSubscriptionUrl);
    }
    final url = await _fastestSubscribeUrl(_withClashFlag(subscribeUrl));
    final actions = ref.read(profilesActionProvider.notifier);
    final matches = [
      for (final profile in ref.read(profilesProvider))
        if (profile.url.isNotEmpty && _isSameSubscription(profile.url, url))
          profile,
    ];
    if (matches.isEmpty) {
      if (!createIfMissing) return;
      await actions.addProfileFromLink(url, label: label);
    } else {
      final kept = matches.first.copyWith(
        url: url,
        label: label == null || label.isEmpty ? matches.first.label : label,
      );
      await actions.updateProfile(kept, showLoading: showLoading);
      for (final duplicate in matches.skip(1)) {
        await actions.deleteProfile(duplicate.id);
      }
    }
    final current = ref.read(currentProfileProvider);
    if (current != null && _isSameSubscription(current.url, url)) {
      await ref
          .read(setupActionProvider.notifier)
          .applyProfile(silence: true, force: true);
    }
  }

  Future<void> logout() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_tokenKey);
    await preferences.remove(_emailKey);
    state = state.copyWith(
      token: '',
      email: '',
      subscribeUrl: '',
      planName: '',
      expiredAt: 0,
      transferEnable: 0,
      upload: 0,
      download: 0,
    );
  }
}

/// The panel reads the requested format from `flag`, and only falls back to the
/// User-Agent, so a renamed client still gets the Clash template. It has to be
/// the Clash.Meta template: this panel serves VLESS nodes only, and the classic
/// `clash` template drops every VLESS proxy, which leaves an empty node list.
String _withClashFlag(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  return uri
      .replace(queryParameters: {...uri.queryParameters, 'flag': 'clashmeta'})
      .toString();
}

/// The panel reads `flag` to choose the template, so the same subscription gets
/// stored under different links across builds. Mirrors also change the host
/// while keeping the token path, so the host is deliberately not part of the key.
bool _isSameSubscription(String first, String second) {
  final left = Uri.tryParse(first);
  final right = Uri.tryParse(second);
  if (left == null || right == null) return first == second;
  return _subscriptionKey(left) == _subscriptionKey(right);
}

String _subscriptionKey(Uri uri) {
  final query = Map<String, String>.from(uri.queryParameters)..remove('flag');
  final keys = query.keys.toList()..sort();
  return '${uri.path}'
      '?${[for (final key in keys) '$key=${query[key]}'].join('&')}';
}

String _normalizeBaseUrl(String value) {
  var url = value.trim();
  if (url.isEmpty) return url;
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'https://$url';
  }
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return url;
}

Map<String, dynamic> _dataOf(dynamic body) {
  if (body is! Map) return const {};
  final data = body['data'];
  if (data is Map) return Map<String, dynamic>.from(data);
  return Map<String, dynamic>.from(body);
}

String _planNameOf(Map<String, dynamic> data) {
  final plan = data['plan'];
  if (plan is Map && plan['name'] != null) return '${plan['name']}';
  return '';
}

int _intOf(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('$value') ?? 0;
}

String _messageOf(DioException error) {
  final data = error.response?.data;
  if (data is Map && data['message'] != null) return '${data['message']}';
  if (error.type == DioExceptionType.connectionTimeout ||
      error.type == DioExceptionType.sendTimeout ||
      error.type == DioExceptionType.receiveTimeout) {
    return currentAppLocalizations.panelTimeout;
  }
  return currentAppLocalizations.panelConnectFailed(
    error.message ?? error.type.name,
  );
}

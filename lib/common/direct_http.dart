import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// Panel and front-page requests must not depend on the running proxy. They are
/// control-plane traffic: a dead node must not take the account page with it.
Dio createDirectDio({
  Duration connectTimeout = const Duration(seconds: 15),
  Duration receiveTimeout = const Duration(seconds: 15),
}) {
  final dio = Dio(
    BaseOptions(connectTimeout: connectTimeout, receiveTimeout: receiveTimeout),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.findProxy = (_) => 'DIRECT';
      return client;
    },
  );
  return dio;
}

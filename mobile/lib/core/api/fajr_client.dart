import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

const appBuild = int.fromEnvironment('FAJR_APP_BUILD');

/// Both foreground requests and background uploads carry account credentials.
Dio fajrClient(String baseUrl, {Dio? client}) {
  final uri = Uri.parse(baseUrl);
  final localDev =
      kDebugMode &&
      uri.scheme == 'http' &&
      const {'localhost', '127.0.0.1', '10.0.2.2', '::1'}.contains(uri.host);
  if ((!localDev && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ArgumentError('Invalid Fajr API endpoint');
  }
  final dio =
      client ??
      Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
        ),
      );
  dio.options.followRedirects = false;
  dio.options.headers['X-Fajr-App-Build'] = '$appBuild';
  return dio;
}

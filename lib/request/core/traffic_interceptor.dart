import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/network/traffic_stats.dart';

/// Batch 304 (#12): counts response bytes into the
/// per-day traffic buckets. Sizes come from the
/// content-length header when the server sends one,
/// otherwise from the decoded body — an estimate, and
/// the stats page labels it as such. Streamed segment
/// downloads carry content-length, so they count too.
class TrafficInterceptor extends Interceptor {
  TrafficInterceptor(this.kind);

  final TrafficKind kind;

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final bytes = estimateResponseBytes(response);
    if (bytes > 0) {
      TrafficStats.record(
        kind,
        bytes,
        source: response.requestOptions.uri.host,
      );
    }
    handler.next(response);
  }

  static int estimateResponseBytes(Response response) {
    final header = response.headers.value('content-length');
    final declared = header == null ? null : int.tryParse(header);
    if (declared != null && declared > 0) return declared;
    final data = response.data;
    return switch (data) {
      String text => utf8.encode(text).length,
      List<int> bytes => bytes.length,
      Map<dynamic, dynamic> map => utf8.encode(jsonEncode(map)).length,
      List<dynamic> list => utf8.encode(jsonEncode(list)).length,
      ResponseBody body => body.contentLength > 0 ? body.contentLength : 0,
      _ => 0,
    };
  }
}

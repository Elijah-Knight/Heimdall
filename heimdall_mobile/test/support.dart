import 'dart:convert';
import 'dart:io';

import 'package:heimdall_mobile/data/api_client.dart';
import 'package:heimdall_mobile/data/models.dart';

// Deliberately public fixture value, never a production credential.
const testToken =
    'a38f02c7b19de640d8e3b5710f2a9c46b760e5d291ac38f04b9e027d13c6a58f';

Json fixtures() =>
    jsonDecode(File('test/fixtures/api.json').readAsStringSync()) as Json;

class FixtureTransport implements ApiTransport {
  final Json responses;
  bool fail = false;
  int calls = 0;
  final List<Map<String, String>> requestHeaders = [];
  ApiException? failure;
  Future<void>? gate;
  FixtureTransport([Json? responses]) : responses = responses ?? fixtures();
  @override
  Future<Json> get(Uri uri, {Map<String, String> headers = const {}}) async {
    calls++;
    requestHeaders.add(Map.of(headers));
    if (gate != null) await gate;
    if (fail) throw const ApiException('Synthetic connection failure');
    if (failure != null) throw failure!;
    final key = uri.path.replaceFirst('/api/v1/', '');
    final response = jsonDecode(jsonEncode(responses[key])) as Json;
    if (response['pagination'] != null) {
      response['pagination'] = {
        'limit': int.parse(uri.queryParameters['limit']!),
        'offset': int.parse(uri.queryParameters['offset']!),
      };
      if (uri.queryParameters['offset'] != '0') response['data'] = <Json>[];
    }
    return response;
  }
}

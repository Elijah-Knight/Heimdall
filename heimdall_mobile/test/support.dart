import 'dart:convert';
import 'dart:io';

import 'package:heimdall_mobile/data/api_client.dart';
import 'package:heimdall_mobile/data/models.dart';

Json fixtures() =>
    jsonDecode(File('test/fixtures/api.json').readAsStringSync()) as Json;

class FixtureTransport implements ApiTransport {
  final Json responses;
  bool fail = false;
  int calls = 0;
  Future<void>? gate;
  FixtureTransport([Json? responses]) : responses = responses ?? fixtures();
  @override
  Future<Json> get(Uri uri) async {
    calls++;
    if (gate != null) await gate;
    if (fail) throw const ApiException('Synthetic connection failure');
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

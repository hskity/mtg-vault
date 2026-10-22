import 'dart:typed_data';
import 'package:http/http.dart' as http;

/// Enforces the budget while receiving, before building an in-memory response.
/// Cancelling the stream also releases the transport on an early rejection.
Future<http.Response> readBoundedResponse(
  http.StreamedResponse response, {
  required int maxBytes,
}) async {
  if (response.contentLength != null && response.contentLength! > maxBytes) {
    await response.stream.listen(null).cancel();
    throw const FormatException('Resposta excede o limite de tamanho.');
  }
  final bytes = BytesBuilder(copy: false);
  var received = 0;
  await for (final chunk in response.stream) {
    received += chunk.length;
    if (received > maxBytes) {
      throw const FormatException('Resposta excede o limite de tamanho.');
    }
    bytes.add(chunk);
  }
  return http.Response.bytes(
    bytes.takeBytes(),
    response.statusCode,
    request: response.request,
    headers: response.headers,
    isRedirect: response.isRedirect,
    persistentConnection: response.persistentConnection,
    reasonPhrase: response.reasonPhrase,
  );
}

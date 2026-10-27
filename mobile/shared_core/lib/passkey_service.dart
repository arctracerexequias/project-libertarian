import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';
import 'network_service.dart';

class PasskeyFailure implements Exception {
  final String message;
  const PasskeyFailure(this.message);
  @override
  String toString() => message;
}

/// Uses ODG's own WebAuthn server; no hosted authentication subscription.
class PasskeyService {
  final Dio _dio;
  final PasskeyAuthenticator _authenticator;
  PasskeyService({Dio? dio, PasskeyAuthenticator? authenticator})
      : _dio = dio ?? NetworkService().dio,
        _authenticator = authenticator ?? PasskeyAuthenticator();
  static const _base = '/identity/auth/passkeys';

  Future<bool> isAvailable() async {
    try {
      final response = await _dio.get('$_base/capabilities');
      if (response.statusCode != 200 || response.data['enabled'] != true) {
        return false;
      }
      final availability = _authenticator.getAvailability();
      if (kIsWeb) return (await availability.web()).hasPasskeySupport;
      if (defaultTargetPlatform == TargetPlatform.android) {
        return (await availability.android()).hasPasskeySupport;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return (await availability.iOS()).hasPasskeySupport;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<dynamic> _request(String path, {Map<String, dynamic>? data}) async {
    try {
      final response = data == null
          ? await _dio.get('$_base$path')
          : await _dio.post('$_base$path', data: data);
      if (response.statusCode != 200 && response.statusCode != 201) {
        final body = response.data;
        throw PasskeyFailure(body is Map && body['error'] is String
            ? body['error'] as String
            : 'Passkey request failed. Please try again.');
      }
      return response.data;
    } on DioException {
      throw const PasskeyFailure('Could not connect. Please try again.');
    }
  }

  Future<Map<String, dynamic>> signIn() async {
    final begin = await _request('/login/begin', data: {});
    final response = await _authenticator.authenticate(
      AuthenticateRequestType.fromJson(
        Map<String, dynamic>.from(begin['options'] as Map),
        preferImmediatelyAvailableCredentials: false,
      ),
    );
    return Map<String, dynamic>.from(await _request('/login/finish', data: {
      'challenge_id': begin['challenge_id'],
      'credential': response.toJson(),
    }));
  }

  Future<void> enroll(String label, String password) async {
    final begin = await _request('/register/begin', data: {
      'label': label.trim(),
      'password': password,
    });
    final response = await _authenticator.register(RegisterRequestType.fromJson(
      Map<String, dynamic>.from(begin['options'] as Map),
    ));
    await _request('/register/finish', data: {
      'challenge_id': begin['challenge_id'],
      'credential': response.toJson(),
    });
  }

  Future<List<Map<String, dynamic>>> list() async {
    final data = await _request('') as List;
    return data.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }

  Future<void> remove(String id, String password) async {
    await _request('/remove', data: {'id': id, 'password': password});
  }
}

String passkeyErrorMessage(Object error) {
  if (error is PasskeyFailure) return error.message;
  if (error is NoCredentialsAvailableException) {
    return 'No passkey was found. Sign in with your password and add one in your profile.';
  }
  if (error is ExcludeCredentialsCanNotBeRegisteredException) {
    return 'This passkey is already registered.';
  }
  if (error is DeviceNotSupportedException) {
    return 'Passkeys are not supported on this device. You can use your password.';
  }
  return 'Could not complete the passkey request. You can still use your password.';
}

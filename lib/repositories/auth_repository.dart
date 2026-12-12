import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../core/auth/role_factory.dart';
import '../core/auth/role_strategy.dart';
import '../core/auth/roles/super_admin_strategy.dart';
import '../core/auth/user_role.dart';
import '../services/api_client.dart';

class AuthSession {
  final String token;
  final String id;
  final String email;
  final RoleStrategy roleStrategy;

  const AuthSession({
    required this.token,
    required this.id,
    required this.email,
    required this.roleStrategy,
  });
}

class AuthRepository {
  /// The only account allowed to act as Super Admin. Any other principal,
  /// even if the backend reports it as such, is resolved to its API role.
  static const String superAdminEmail = 'support.fluey.app@gmail.com';

  final ApiClient apiClient;
  final FlutterSecureStorage storage;

  AuthRepository({
    required this.apiClient,
    required this.storage,
  });

  static bool isSuperAdminEmail(String email) =>
      email.trim().toLowerCase() == superAdminEmail;

  static RoleStrategy resolveRole({required String email, String? apiRole}) {
    if (isSuperAdminEmail(email)) {
      return SuperAdminStrategy();
    }

    UserRole role;
    try {
      role = UserRole.fromString(apiRole);
    } on ArgumentError {
      throw ApiException('Server did not return a valid account role.');
    }
    if (role == UserRole.superAdmin) {
      throw ApiException(
        'This account is not authorized for Super Admin access.',
      );
    }
    return RoleFactory.create(role);
  }

  Future<AuthSession> login({
    required String email,
    required String password,
    String? mode,
  }) async {
    final loginMode =
        mode ?? (isSuperAdminEmail(email) ? 'super_admin' : 'user');

    final data = await apiClient.post(
      '/auth/login',
      withAuth: false,
      body: {
        'email': email.trim(),
        'password': password,
        'mode': loginMode,
      },
    );

    final token = (data['token'] ?? '').toString();
    final user = (data['user'] as Map<String, dynamic>?) ?? <String, dynamic>{};

    if (token.isEmpty) {
      throw ApiException('Authentication token missing from server response.');
    }

    final resolvedEmail = user['email']?.toString() ?? email.trim();
    final roleStrategy = resolveRole(
      email: resolvedEmail,
      apiRole: user['role']?.toString(),
    );

    await storage.write(key: ApiClient.tokenKey, value: token);

    return AuthSession(
      token: token,
      id: user['id']?.toString() ?? '',
      email: resolvedEmail,
      roleStrategy: roleStrategy,
    );
  }

  Future<AuthSession?> restoreSession() async {
    final token = await storage.read(key: ApiClient.tokenKey);
    if (token == null || token.isEmpty) return null;

    try {
      final data = await apiClient.get('/auth/me', withAuth: true);
      final user = (data['user'] as Map<String, dynamic>?) ?? <String, dynamic>{};
      final email = user['email']?.toString() ?? '';

      return AuthSession(
        token: token,
        id: user['id']?.toString() ?? '',
        email: email,
        roleStrategy: resolveRole(
          email: email,
          apiRole: user['role']?.toString(),
        ),
      );
    } catch (_) {
      await logout();
      return null;
    }
  }

  Future<void> logout() async {
    await storage.delete(key: ApiClient.tokenKey);
  }
}
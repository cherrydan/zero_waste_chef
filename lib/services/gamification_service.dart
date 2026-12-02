import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:zero_waste_chef/services/app_logger.dart';

import '../models/chef_stats.dart';

/// Display-only client. All awards are recorded by the Worker during /generate.
class GamificationService {
  ChefStats _stats = const ChefStats();
  String? _ownerUid;
  int _loadVersion = 0;
  bool _isLoaded = false;

  ChefStats get stats =>
      FirebaseAuth.instance.currentUser?.uid == _ownerUid
          ? _stats
          : const ChefStats();

  bool get isLoaded => _isLoaded &&
      _ownerUid != null &&
      FirebaseAuth.instance.currentUser?.uid == _ownerUid;

  Future<void> load() async {
    final version = ++_loadVersion;
    final user = FirebaseAuth.instance.currentUser;
    _stats = const ChefStats();
    _ownerUid = user?.uid;
    _isLoaded = false;
    if (user == null) return;

    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw Exception('SIGN_IN_REQUIRED');
      }
      final response = await http.get(
        Uri.parse(
          'https://zero-waste-chef-api.danilcerepuhin.workers.dev/stats',
        ),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('STATS_HTTP_${response.statusCode}');
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
      final loaded = ChefStats.fromMap(
        Map<String, dynamic>.from(body['stats'] as Map),
      );
      if (version != _loadVersion ||
    FirebaseAuth.instance.currentUser?.uid != user.uid) {
  return;
}
      _stats = loaded;
      _isLoaded = true;
    } catch (e, stack) {
      // Do not trust old SharedPreferences or Firestore values on failure.
      logger.w('Could not load server stats', error: e, stackTrace: stack);
    }
  }

  // Compatibility with screens outside the supplied files. These methods only
  // refresh the server balance; their arguments can never award any XP.
  Future<void> addXp(int amount) => load();

  Future<void> recordRecipeGenerated({int xpReward = 25}) => load();
}

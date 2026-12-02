import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/gamification_service.dart';
import '../models/chef_stats.dart';
import '../l10n/app_localizations.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  final GamificationService _gamificationService = GamificationService();
  bool _isLoading = true;
  int _requestVersion = 0;
  String? _requestedUid;
  StreamSubscription<User?>? _authSubscription;
  TabController? _tabController;
  int? _previousTab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadStats();
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (mounted && user?.uid != _requestedUid) _loadStats();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = DefaultTabController.maybeOf(context);
    if (!identical(controller, _tabController)) {
      _tabController?.removeListener(_onTabChanged);
      _tabController = controller;
      _previousTab = controller?.index;
      controller?.addListener(_onTabChanged);
    }
  }

  void _onTabChanged() {
    final index = _tabController?.index;
    if (index == _previousTab) return;
    _previousTab = index;
    // Current navigation order: Fridge, Favorites, Profile.
    if (index == 2 && mounted) _loadStats();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted &&
        (_tabController == null || _tabController!.index == 2)) {
      _loadStats();
    }
  }

  @override
  void dispose() {
    ++_requestVersion;
    _authSubscription?.cancel();
    _tabController?.removeListener(_onTabChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadStats() async {
    if (!mounted) return;
    final version = ++_requestVersion;
    _requestedUid = FirebaseAuth.instance.currentUser?.uid;
    setState(() => _isLoading = true);
    try {
      await _gamificationService.load();
    } finally {
      if (mounted && version == _requestVersion) {
        setState(() => _isLoading = false);
      }
    }
  }

  String _text(BuildContext context, String en, String ru, String es) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'ru': return ru;
      case 'es': return es;
      default: return en;
    }
  }

  Widget _buildStatsError(BuildContext context, bool signedIn) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          const Icon(Icons.cloud_off, color: Colors.grey, size: 32),
          const SizedBox(height: 12),
          Text(
            signedIn
                ? _text(context,
                    'Could not load your progress. Check your connection and try again.',
                    'Не удалось загрузить прогресс. Проверьте соединение и повторите попытку.',
                    'No se pudo cargar tu progreso. Comprueba la conexión e inténtalo de nuevo.')
                : _text(context,
                    'Sign in to see your progress.',
                    'Войдите в аккаунт, чтобы увидеть прогресс.',
                    'Inicia sesión para ver tu progreso.'),
            textAlign: TextAlign.center,
          ),
          if (signedIn) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loadStats,
              icon: const Icon(Icons.refresh),
              label: Text(_text(context, 'Try again', 'Повторить', 'Reintentar')),
            ),
          ],
        ],
      ),
    );
  }

  String _getRankTitle(BuildContext context, int level) {
    final l10n = AppLocalizations.of(context)!;
    switch (level) {
      case 1:
        return l10n.rankRookie;
      case 2:
        return l10n.rankArtisan;
      case 3:
        return l10n.rankAlchemist;
      case 4:
        return l10n.rankSousChef;
      default:
        return l10n.rankExecutive;
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final AuthService authService = AuthService();
    final l10n = AppLocalizations.of(context)!;
    final stats = _gamificationService.stats;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadStats,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(24.0),
            child: Column(
              children: [
                const SizedBox(height: 20),

                // 1. Аватарка
                Center(
                  child: Stack(
                    children: [
                      CircleAvatar(
                        radius: 60,
                        backgroundColor: Colors.green.shade100,
                        backgroundImage: user?.photoURL != null
                            ? NetworkImage(user!.photoURL!)
                            : null,
                        child: user?.photoURL == null
                            ? const Icon(Icons.person, size: 60, color: Colors.green)
                            : null,
                      ),
                      Positioned(
                        bottom: 0,
                        right: 4,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.verified, color: Colors.white, size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // 2. Имя
                Text(
                  user?.displayName ?? 'Chef',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),

                // 3. Email
                Text(
                  user?.email ?? '',
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 24),

                const Divider(),
                const SizedBox(height: 16),

                // 4. КАРТОЧКА ГЕЙМИФИКАЦИИ (Chef Tier & XP)
                _isLoading
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24.0),
                          child: CircularProgressIndicator(color: Colors.green),
                        ),
                      )
                    : _gamificationService.isLoaded
                        ? Column(
                            children: [
                              _buildChefCard(context, stats),
                              TextButton.icon(
                                onPressed: _loadStats,
                                icon: const Icon(Icons.refresh),
                                label: Text(_text(context, 'Refresh', 'Обновить', 'Actualizar')),
                              ),
                            ],
                          )
                        : _buildStatsError(context, user != null),

                const SizedBox(height: 32),

                // 5. Кнопка Выхода
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.logout, color: Colors.red),
                    label: Text(
                      l10n.logoutButton,
                      style: const TextStyle(color: Colors.red),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.red),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () async {
                      await authService.signOut();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChefCard(BuildContext context, ChefStats stats) {
    final rankTitle = _getRankTitle(context, stats.level);

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade600,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.military_tech,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_text(context, 'Level', 'Уровень', 'Nivel')} ${stats.level} • $rankTitle',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${stats.xp} ${_text(context, 'Total XP', 'XP всего', 'XP totales')}',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Полоска прогресса
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: stats.levelProgress,
                minHeight: 10,
                backgroundColor: Colors.green.shade100,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.green.shade700),
              ),
            ),
            const SizedBox(height: 8),

            // Подпись под полоской: сколько XP до следующего уровня
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(
                  '${stats.xpIntoLevel} XP',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                Text(
                  stats.level >= ChefStats.levelThresholds.length
                      ? _text(context, 'MAX LEVEL', 'МАКС. УРОВЕНЬ', 'NIVEL MÁXIMO')
                      : '${stats.xpToNextLevel} ${_text(context, 'XP to next level', 'XP до следующего уровня', 'XP para el siguiente nivel')}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.green.shade900,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
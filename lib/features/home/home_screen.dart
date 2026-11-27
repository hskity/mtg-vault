import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../collection/collection_screen.dart';
import '../decks/decks_screen.dart';
import '../life_counter/life_counter_screen.dart';
import '../matches/match_history_screen.dart';
import '../scanner/scanner_screen.dart';
import '../sync/sync_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store, required this.api});
  final CollectionStore store;
  final ScryfallClient api;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              children: [
                Row(
                  children: [
                    Image.asset(
                      'assets/branding/vault_mark.png',
                      width: 48,
                      height: 48,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'MTG Vault',
                        style: text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 40),
                Text(
                  'Cada carta.\nA edição certa.',
                  style: text.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Reconheça, confira e organize sua coleção de Magic.',
                  style: text.bodyLarge?.copyWith(color: AppTheme.muted),
                ),
                const SizedBox(height: 32),
                _HomeAction(
                  title: 'Scanner rápido',
                  primary: true,
                  subtitle: 'Catalogue várias cartas em sequência.',
                  icon: Icons.bolt_rounded,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          ScannerScreen(store: store, api: api, quick: true),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _HomeAction(
                  title: 'Minhas coleções',
                  subtitle: 'Consulte suas cartas e quantidades.',
                  icon: Icons.collections_bookmark_outlined,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CollectionScreen(store: store, api: api),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _HomeAction(
                  title: 'Meus decks',
                  subtitle: 'Monte listas, categorias e curva de mana.',
                  icon: Icons.style_outlined,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DecksScreen(store: store, api: api),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _HomeAction(
                  title: 'Contador de vida',
                  subtitle: 'Mesa de Commander (2–6 jogadores), dano e dados.',
                  icon: Icons.favorite_outline,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LifeCounterScreen(store: store),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _HomeAction(
                  title: 'Histórico de partidas',
                  subtitle: 'Vitórias, edições dos decks e comparações.',
                  icon: Icons.emoji_events_outlined,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MatchHistoryScreen(store: store),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _HomeAction(
                  title: 'Conta e Sincronização',
                  subtitle: 'Acesse seus decks em qualquer lugar via servidor.',
                  icon: Icons.cloud_sync_outlined,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SyncScreen(store: store),
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  'Sua coleção começa com a impressão correta.',
                  style: text.bodySmall?.copyWith(color: AppTheme.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeAction extends StatelessWidget {
  const _HomeAction({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.primary = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final foreground = primary ? AppTheme.background : AppTheme.foreground;
    return Material(
      color: primary ? AppTheme.accent : AppTheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(icon, color: foreground, size: 30),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: primary ? AppTheme.background : AppTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: foreground),
            ],
          ),
        ),
      ),
    );
  }
}

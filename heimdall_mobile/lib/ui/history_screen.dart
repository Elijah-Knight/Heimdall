import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/realm_controller.dart';
import 'components.dart';
import 'format.dart';
import 'theme.dart';

class HistoryScreen extends StatelessWidget {
  final RealmController controller;
  const HistoryScreen({super.key, required this.controller});
  @override
  Widget build(BuildContext context) => PageBody(
    onRefresh: controller.refresh,
    children: [
      const SectionTitle(
        'Chronicle of the realm',
        caption: 'Sessions remembered. All times are local to this device.',
      ),
      if (controller.sessions.isEmpty)
        const EmptyNotice(
          'No sessions recorded',
          'Player session history will appear as connections are observed.',
          icon: Icons.menu_book_outlined,
        ),
      for (final session in controller.sessions)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _SessionCard(session, controller),
        ),
      const SectionTitle(
        'Recent activity',
        caption: 'Newest observations first',
      ),
      if (controller.activity.isEmpty)
        const EmptyNotice(
          'No activity recorded',
          'The chronicle begins with the first server observation.',
          icon: Icons.history,
        ),
      if (controller.activity.isNotEmpty)
        RealmCard(
          child: Column(
            children: controller.activity.map((e) => ActivityTile(e)).toList(),
          ),
        ),
      if (controller.sessionsHaveMore || controller.activityHasMore)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: OutlinedButton.icon(
            onPressed: controller.busy ? null : controller.loadMore,
            icon: const Icon(Icons.expand_more),
            label: const Text('Load older records'),
          ),
        ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: controller.busy ? null : controller.refresh,
        icon: const Icon(Icons.refresh),
        label: const Text('Refresh history'),
      ),
    ],
  );
}

class _SessionCard extends StatelessWidget {
  final Session session;
  final RealmController controller;
  const _SessionCard(this.session, this.controller);
  @override
  Widget build(BuildContext context) {
    CharacterObservation? character = session.characters.isEmpty
        ? null
        : session.characters.last;
    // Older backend responses may lack session observations. Only use an exact
    // session link from players; never substitute a player's latest character.
    if (character == null) {
      for (final player in controller.snapshot?.players ?? <Player>[]) {
        if (player.id == session.playerId) {
          character = player.characterFor(session.id);
        }
      }
    }
    final active = session.state != 'ended';
    final duration = session.durationSeconds != null
        ? Duration(seconds: session.durationSeconds!.toInt())
        : active
        ? elapsed(session.connectedAt, controller.lastRefresh ?? DateTime.now())
        : null;
    return RealmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            character?.name ?? 'Unnamed traveler',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 5),
          Text(
            session.statusLabel,
            style: const TextStyle(fontSize: 12, color: mutedGold),
          ),
          if (character != null && character.confidence != 'confirmed')
            Text(
              'Character link ${character.confidence}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 14),
          Text(
            '${session.identityConfidence == 'inferred' ? 'First observed' : 'Arrived'}  ${formatTime(session.connectedAt)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!active)
            Text(
              '${session.endKind == 'confirmed' ? 'Departed' : 'Ending observed'}  ${formatTime(session.disconnectedAt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          Text(
            '${session.endKind == 'inferred' || active ? 'Estimated · ' : ''}${formatDuration(duration)}',
            style: const TextStyle(color: gold),
          ),
          if (session.endKind == 'inferred')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Individual departure time is inferred from server evidence.',
                style: TextStyle(color: secondaryText, fontSize: 12),
              ),
            ),
          if (session.endKind == 'unknown')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Continuity was lost. Exact departure time is unknown.',
                style: TextStyle(color: secondaryText, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/realm_controller.dart';
import 'components.dart';
import 'format.dart';
import 'theme.dart';

class RealmScreen extends StatelessWidget {
  final RealmController controller;
  const RealmScreen({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final data = controller.snapshot;
    return PageBody(
      onRefresh: controller.refresh,
      children: [
        const SizedBox(height: 12),
        const Center(child: RuneCrest()),
        const SizedBox(height: 14),
        Text(
          'HEIMDALL',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const SizedBox(height: 4),
        const Text(
          'G U A R D I A N   O F   T H E   R E A L M',
          textAlign: TextAlign.center,
          style: TextStyle(color: mutedGold, fontSize: 10, height: 1.8),
        ),
        const SizedBox(height: 28),
        if (data == null && controller.busy)
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (data == null && !controller.busy)
          const EmptyNotice(
            'Awaiting the realm',
            'Connect to your realm service in Settings, or refresh to try again.',
            icon: Icons.explore_outlined,
          ),
        if (data != null) ...[
          RealmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'YOUR REALM',
                      style: TextStyle(
                        color: mutedGold,
                        letterSpacing: 2,
                        fontSize: 10,
                      ),
                    ),
                    AvailabilityBadge(data.status.availability),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  data.status.worldName,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  data.status.serverName,
                  style: const TextStyle(color: secondaryText),
                ),
                const Divider(),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    const Text(
                      'Travelers in the realm',
                      style: TextStyle(color: secondaryText),
                    ),
                    Text(
                      '${data.status.reportedPlayers ?? '—'} / ${data.status.maxPlayers}',
                      style: const TextStyle(
                        color: gold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    backgroundColor: background,
                    color: mutedGold,
                    value:
                        data.status.reportedPlayers == null ||
                            data.status.maxPlayers <= 0
                        ? 0
                        : (data.status.reportedPlayers! /
                                  data.status.maxPlayers)
                              .clamp(0.0, 1.0),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  data.status.evidenceFresh
                      ? 'Count reported by the server'
                      : 'Last reported count · ${formatTime(data.status.lastEvidence)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (data.status.availability == Availability.starting)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Process running · awaiting game initialization',
                      style: TextStyle(color: mutedGold, fontSize: 12),
                    ),
                  ),
                if (data.status.availability == Availability.unknown)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Current server availability cannot be confirmed.',
                      style: TextStyle(color: secondaryText, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          const SectionTitle(
            'The company',
            caption: 'Observed connections. Presence may be uncertain even while the server is running.',
          ),
          if (data.online.isEmpty)
            const EmptyNotice(
              'No travelers observed',
              'No open player sessions were reported. An incomplete log may not identify every traveler.',
            ),
          for (final player in data.online)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _PlayerCard(player, controller),
            ),
          const SectionTitle(
            'Whispers of the realm',
            caption: 'Recent connections and departures',
          ),
          if (_recent(data.activity.items).isEmpty)
            const EmptyNotice(
              'The realm is quiet',
              'New connections and departures will appear here.',
              icon: Icons.history,
            ),
          if (_recent(data.activity.items).isNotEmpty)
            RealmCard(
              child: Column(
                children: _recent(data.activity.items)
                    .map((e) => ActivityTile(e))
                    .toList(),
              ),
            ),
        ],
        const SizedBox(height: 24),
        Text(
          controller.lastRefresh == null
              ? 'No successful refresh yet'
              : 'Last successful refresh\n${formatTime(controller.lastRefresh)}',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Center(
          child: OutlinedButton.icon(
            onPressed: controller.busy ? null : controller.refresh,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Refresh realm'),
          ),
        ),
      ],
    );
  }

  List<Activity> _recent(List<Activity> events) => events
      .where(
        (e) => [
          'connect',
          'join_count',
          'disconnect_id',
          'disconnect_count',
        ].contains(e.kind),
      )
      .take(6)
      .toList();
}

class _PlayerCard extends StatelessWidget {
  final Player player;
  final RealmController controller;
  const _PlayerCard(this.player, this.controller);
  @override
  Widget build(BuildContext context) {
    final current = player.session;
    final character = player.characterFor(current?.id);
    final uncertain =
        current?.state == 'uncertain' || player.presence == 'possibly_online';
    final end = controller.stale
        ? controller.lastRefresh ?? DateTime.now()
        : DateTime.now();
    return RealmCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.person_outline, color: mutedGold),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  character?.name ?? 'Unnamed traveler',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 5),
                Text(
                  uncertain ? 'Presence uncertain' : 'Observed online',
                  style: TextStyle(
                    fontSize: 12,
                    color: uncertain ? mutedGold : onlineGreen,
                  ),
                ),
                if (character != null && character.confidence != 'confirmed')
                  Text(
                    'Character link ${character.confidence}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 10),
                Text(
                  '${current?.confidence == 'inferred' ? 'First observed' : 'Connected'} ${formatTime(current?.connectedAt)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '${uncertain ? 'Elapsed estimate' : 'Session'} · ${formatDuration(elapsed(current?.connectedAt, end))}${controller.stale ? ' · at last refresh' : ''}',
                  style: const TextStyle(color: gold, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

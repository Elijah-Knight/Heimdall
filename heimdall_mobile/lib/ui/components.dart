import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import 'format.dart';
import 'theme.dart';

class RuneCrest extends StatelessWidget {
  final double size;
  const RuneCrest({super.key, this.size = 70});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Heimdall guardian crest',
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CrestPainter()),
    ),
  );
}

class _CrestPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 80, size.height / 80);
    final paint = Paint()
      ..color = mutedGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final shield = Path()
      ..moveTo(40, 4)
      ..lineTo(69, 19)
      ..lineTo(66, 50)
      ..lineTo(40, 75)
      ..lineTo(14, 50)
      ..lineTo(11, 19)
      ..close();
    canvas.drawPath(shield, paint);
    canvas.drawPath(
      Path()
        ..moveTo(40, 16)
        ..lineTo(40, 61)
        ..moveTo(40, 32)
        ..lineTo(25, 23)
        ..lineTo(25, 41)
        ..lineTo(40, 50)
        ..lineTo(55, 41)
        ..lineTo(55, 23)
        ..lineTo(40, 32),
      paint,
    );
    canvas.drawCircle(const Offset(40, 9), 2, Paint()..color = gold);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class SectionTitle extends StatelessWidget {
  final String title;
  final String? caption;
  const SectionTitle(this.title, {super.key, this.caption});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(width: 4, height: 18, color: mutedGold),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ],
        ),
        if (caption != null)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(caption!, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    ),
  );
}

class RealmCard extends StatelessWidget {
  final Widget child;
  const RealmCard({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(20), child: child),
  );
}

class EmptyNotice extends StatelessWidget {
  final String title, message;
  final IconData icon;
  const EmptyNotice(
    this.title,
    this.message, {
    super.key,
    this.icon = Icons.park_outlined,
  });
  @override
  Widget build(BuildContext context) => RealmCard(
    child: Column(
      children: [
        Icon(icon, color: mutedGold, size: 32),
        const SizedBox(height: 12),
        Text(title, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

class AvailabilityBadge extends StatelessWidget {
  final Availability value;
  const AvailabilityBadge(this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    final color = value == Availability.online
        ? onlineGreen
        : value == Availability.starting
        ? gold
        : secondaryText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: 7),
          Text(
            '${value.name[0].toUpperCase()}${value.name.substring(1)}',
            style: TextStyle(color: color, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class ActivityTile extends StatelessWidget {
  final Activity activity;
  const ActivityTile(this.activity, {super.key});
  @override
  Widget build(BuildContext context) {
    final lost =
        activity.kind.contains('disconnect') || activity.kind == 'shutdown';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            lost ? Icons.logout : Icons.history_toggle_off,
            color: mutedGold,
            size: 20,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(activity.label),
                const SizedBox(height: 4),
                Text(
                  activity.occurredAt == null
                      ? 'Observed ${formatTime(activity.observedAt)} · event time unknown'
                      : formatTime(activity.occurredAt),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (activity.details.count != null)
                  Text(
                    'Reported players: ${activity.details.count}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (activity.details.confidence != null)
                  Text(
                    'Identity ${activity.details.confidence}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PageBody extends StatelessWidget {
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  const PageBody({super.key, required this.children, this.onRefresh});
  @override
  Widget build(BuildContext context) {
    final body = ListView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
      physics: const AlwaysScrollableScrollPhysics(),
      children: children,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: onRefresh == null
            ? body
            : RefreshIndicator(onRefresh: onRefresh!, child: body),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../data/settings.dart';

class RealmController extends ChangeNotifier {
  AppSettings settings;
  final SettingsStore store;
  final ApiClient Function(String, String) clientFactory;
  RealmSnapshot? snapshot;
  List<Session> sessions = [];
  List<Activity> activity = [];
  bool sessionsHaveMore = false, activityHasMore = false;
  bool busy = false, foreground = true;
  int destination = 0;
  String? error;
  DateTime? lastRefresh;
  Timer? _poll, _clock;
  bool _disposed = false, _pendingRefresh = false;
  int _generation = 0;
  int _retryAfterSeconds = 0;
  bool _requiresSettings = false;
  Future<void>? _inFlight;

  RealmController({
    required this.settings,
    required this.store,
    ApiClient Function(String, String)? clientFactory,
  }) : clientFactory =
           clientFactory ?? ((url, token) => ApiClient(url, token: token));

  bool get stale =>
      error != null ||
      !foreground ||
      (lastRefresh != null &&
          DateTime.now().difference(lastRefresh!).inSeconds >
              settings.refreshSeconds * 2);

  void start() {
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (foreground && destination == 0) notifyListeners();
    });
    unawaited(refresh());
  }

  void _schedule() {
    _poll?.cancel();
    if (!_disposed && foreground && destination == 0 && !_requiresSettings) {
      _poll = Timer(
        Duration(
          seconds: _retryAfterSeconds > settings.refreshSeconds
              ? _retryAfterSeconds
              : settings.refreshSeconds,
        ),
        () => unawaited(refresh()),
      );
    }
  }

  void selectDestination(int value) {
    destination = value;
    _poll?.cancel();
    notifyListeners();
    if (value == 0 && foreground) {
      if (busy) {
        _pendingRefresh = true;
      } else {
        unawaited(refresh());
      }
    }
  }

  void setForeground(bool value) {
    foreground = value;
    _poll?.cancel();
    notifyListeners();
    if (value && destination == 0) {
      if (busy) {
        _pendingRefresh = true;
      } else {
        unawaited(refresh());
      }
    }
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    if (busy) return _inFlight ?? Future.value();
    _inFlight = _load();
    return _inFlight!;
  }

  Future<void> _load() async {
    busy = true;
    _poll?.cancel();
    final generation = _generation;
    notifyListeners();
    try {
      final data = await clientFactory(
        settings.baseUrl,
        settings.authToken,
      ).snapshot();
      if (_disposed || generation != _generation) return;
      snapshot = data;
      sessions = data.sessions.items;
      activity = data.activity.items;
      sessionsHaveMore = data.sessions.hasMore;
      activityHasMore = data.activity.hasMore;
      lastRefresh = DateTime.now();
      error = null;
      _requiresSettings = false;
      _retryAfterSeconds = 0;
    } catch (e) {
      if (!_disposed && generation == _generation) {
        _requiresSettings = e is ApiException && e.requiresSettings;
        _retryAfterSeconds = e is ApiException ? e.retryAfterSeconds ?? 0 : 0;
        error = e is ApiException
            ? e.message
            : 'Could not load realm data. Please try again.';
      }
    } finally {
      busy = false;
      if (!_disposed) {
        notifyListeners();
        if (_pendingRefresh &&
            foreground &&
            destination == 0 &&
            !_requiresSettings &&
            _retryAfterSeconds == 0) {
          _pendingRefresh = false;
          scheduleMicrotask(() => unawaited(refresh()));
        } else {
          _schedule();
        }
      }
    }
  }

  Future<void> loadMore() async {
    if (busy || _disposed) return;
    busy = true;
    final generation = _generation;
    notifyListeners();
    try {
      final api = clientFactory(settings.baseUrl, settings.authToken);
      final results = await Future.wait<Object?>([
        sessionsHaveMore
            ? api.sessions(offset: sessions.length)
            : Future.value(null),
        activityHasMore
            ? api.activity(offset: activity.length)
            : Future.value(null),
      ]);
      if (_disposed || generation != _generation) return;
      if (results[0] case final PageResult<Session> page) {
        final existing = sessions.map((s) => s.id).toSet();
        sessions = [
          ...sessions,
          ...page.items.where((s) => !existing.contains(s.id)),
        ];
        sessionsHaveMore = page.hasMore;
      }
      if (results[1] case final PageResult<Activity> page) {
        final existing = activity.map((s) => s.id).toSet();
        activity = [
          ...activity,
          ...page.items.where((s) => !existing.contains(s.id)),
        ];
        activityHasMore = page.hasMore;
      }
    } catch (e) {
      if (!_disposed && generation == _generation) {
        error = e is ApiException
            ? e.message
            : 'Could not load more history. Your existing data is retained.';
        _requiresSettings = e is ApiException && e.requiresSettings;
        _retryAfterSeconds = e is ApiException ? e.retryAfterSeconds ?? 0 : 0;
      }
    } finally {
      busy = false;
      if (!_disposed) {
        notifyListeners();
        _schedule();
      }
    }
  }

  Future<void> saveSettings(AppSettings value) async {
    await store.save(value);
    if (_disposed) return;
    final changedServer =
        settings.baseUrl != value.baseUrl ||
        settings.authToken != value.authToken;
    settings = value;
    _requiresSettings = false;
    _retryAfterSeconds = 0;
    if (changedServer) {
      _generation++;
      snapshot = null;
      sessions = [];
      activity = [];
      lastRefresh = null;
      error = null;
    }
    notifyListeners();
    _schedule();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }
}

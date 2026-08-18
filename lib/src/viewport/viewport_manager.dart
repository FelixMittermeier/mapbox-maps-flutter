part of '../../mapbox_maps_flutter.dart';

/// Configuration that controls native viewport behavior.
class ViewportOptions {
  const ViewportOptions({
    this.transitionsToIdleUponUserInteraction = true,
  });

  /// Whether user or touch interaction automatically transitions the native
  /// viewport to [ViewportStatusKind.idle].
  final bool transitionsToIdleUponUserInteraction;

  Map<String, Object?> _toMap() => <String, Object?>{
        'transitionsToIdleUponUserInteraction':
            transitionsToIdleUponUserInteraction,
      };
}

/// The high-level activity currently owned by the native viewport manager.
enum ViewportStatusKind { idle, state, transition, unknown }

/// The viewport state associated with a native status, when known.
enum ViewportStateKind {
  followPuck,
  overview,
  styleDefault,
  unknown,
}

/// Why the native viewport changed status.
enum ViewportStatusChangeReason {
  transitionStarted,
  transitionSucceeded,
  transitionFailed,
  userInteraction,
  idleRequested,
  unknown,
}

/// A platform-independent description of native viewport status.
class ViewportStatus {
  const ViewportStatus({required this.kind, this.stateKind});

  final ViewportStatusKind kind;

  /// Current state for [ViewportStatusKind.state], or the destination state for
  /// [ViewportStatusKind.transition].
  final ViewportStateKind? stateKind;

  bool get isFollowingPuck =>
      (kind == ViewportStatusKind.state ||
          kind == ViewportStatusKind.transition) &&
      stateKind == ViewportStateKind.followPuck;

  factory ViewportStatus._fromMap(Map<Object?, Object?> value) {
    final stateKind = value['stateKind'];
    return ViewportStatus(
      kind: _viewportStatusKind(value['kind']),
      stateKind: stateKind is String ? _viewportStateKind(stateKind) : null,
    );
  }
}

/// One observed native viewport status change.
class ViewportStatusChange {
  const ViewportStatusChange({
    required this.from,
    required this.to,
    required this.reason,
  });

  final ViewportStatus from;
  final ViewportStatus to;
  final ViewportStatusChangeReason reason;

  factory ViewportStatusChange._fromMap(Map<Object?, Object?> value) {
    return ViewportStatusChange(
      from: ViewportStatus._fromMap(
          (value['from'] as Map).cast<Object?, Object?>()),
      to: ViewportStatus._fromMap(
          (value['to'] as Map).cast<Object?, Object?>()),
      reason: _viewportStatusChangeReason(value['reason'] as String?),
    );
  }
}

typedef OnViewportStatusChangedListener = void Function(
    ViewportStatusChange change);

/// Controls and observes the native viewport manager for a [MapboxMap].
class ViewportManager {
  ViewportManager._(this._messenger, this._platform);

  final _ViewportMessenger _messenger;
  final _MapboxMapsPlatform _platform;

  Future<void> updateSettings(ViewportOptions options) {
    return _platform.updateViewportSettings(options);
  }

  Future<ViewportStatus> getStatus() {
    return _platform.getViewportStatus();
  }

  Future<void> setStatusChangedListener(
      OnViewportStatusChangedListener? listener) {
    return _platform.setViewportStatusChangedListener(listener);
  }

  /// Transitions the native viewport manager to [state].
  Future<bool> transitionTo(
    ViewportState state, {
    ViewportTransition? transition,
  }) {
    return _messenger.transition(
      state._toStorage(),
      transition?._toStorage(),
    );
  }
}

ViewportStatusKind _viewportStatusKind(Object? value) => switch (value) {
      'state' => ViewportStatusKind.state,
      'transition' => ViewportStatusKind.transition,
      'idle' => ViewportStatusKind.idle,
      _ => ViewportStatusKind.unknown,
    };

ViewportStateKind _viewportStateKind(String value) => switch (value) {
      'followPuck' => ViewportStateKind.followPuck,
      'overview' => ViewportStateKind.overview,
      'styleDefault' => ViewportStateKind.styleDefault,
      _ => ViewportStateKind.unknown,
    };

ViewportStatusChangeReason _viewportStatusChangeReason(String? value) =>
    switch (value) {
      'transitionStarted' => ViewportStatusChangeReason.transitionStarted,
      'transitionSucceeded' => ViewportStatusChangeReason.transitionSucceeded,
      'transitionFailed' => ViewportStatusChangeReason.transitionFailed,
      'userInteraction' => ViewportStatusChangeReason.userInteraction,
      'idleRequested' => ViewportStatusChangeReason.idleRequested,
      _ => ViewportStatusChangeReason.unknown,
    };

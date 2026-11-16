import 'package:flutter_test/flutter_test.dart';
import 'package:aruviflutter/services/listen_together_service.dart';

void main() {
  group('SyncDriftMath — Clock Offset & Authoritative Playback Sync', () {
    test('estimateClockOffsetMs compensates half-RTT and local clock skew', () {
      // Server timestamp at midpoint = 100_080; client sent at 100_000, received at 100_160 (RTT = 160ms).
      // True server time at recv = 100_080 + 80 = 100_160 => offset = 0ms.
      final zeroSkewOffset = SyncDriftMath.estimateClockOffsetMs(
        clientSentAtMs: 100000,
        clientRecvAtMs: 100160,
        serverTimestampMs: 100080,
      );
      expect(zeroSkewOffset, 0);

      // Client clock is 2,500ms behind server:
      // clientSent = 97_500, clientRecv = 97_700 (RTT = 200ms), serverTs = 100_100
      // Expected offset = 100_100 + 100 - 97_700 = +2500ms
      final behindOffset = SyncDriftMath.estimateClockOffsetMs(
        clientSentAtMs: 97500,
        clientRecvAtMs: 97700,
        serverTimestampMs: 100100,
      );
      expect(behindOffset, 2500);
    });

    test('3 devices with skewed local clocks converge to identical targetPositionMs', () {
      const int serverStateUpdatedAtMs = 500000;
      const int basePositionMs = 42000; // 42.0s into song

      // At true server instant T = 505_000 (5.0s later), authoritative pos = 47_000ms.
      // Device A: exact clock (offset 0, localNow = 505_000)
      final posA = SyncDriftMath.computeTargetPositionMs(
        basePositionMs: basePositionMs,
        stateUpdatedAtMs: serverStateUpdatedAtMs,
        isPlaying: true,
        playbackSpeed: 1.0,
        localNowMs: 505000,
        clockOffsetMs: 0,
      );

      // Device B: clock +1,500ms fast (offset = -1500, localNow = 506_500)
      final posB = SyncDriftMath.computeTargetPositionMs(
        basePositionMs: basePositionMs,
        stateUpdatedAtMs: serverStateUpdatedAtMs,
        isPlaying: true,
        playbackSpeed: 1.0,
        localNowMs: 506500,
        clockOffsetMs: -1500,
      );

      // Device C: clock -800ms slow (offset = +800, localNow = 504_200)
      final posC = SyncDriftMath.computeTargetPositionMs(
        basePositionMs: basePositionMs,
        stateUpdatedAtMs: serverStateUpdatedAtMs,
        isPlaying: true,
        playbackSpeed: 1.0,
        localNowMs: 504200,
        clockOffsetMs: 800,
      );

      expect(posA, 47000);
      expect(posB, 47000);
      expect(posC, 47000);
    });

    test('computeTargetPositionMs holds basePositionMs when paused', () {
      final pausedPos = SyncDriftMath.computeTargetPositionMs(
        basePositionMs: 18500,
        stateUpdatedAtMs: 100000,
        isPlaying: false,
        playbackSpeed: 1.0,
        localNowMs: 120000,
        clockOffsetMs: 0,
      );
      expect(pausedPos, 18500);
    });

    test('decideCorrection avoids audio restarts for tiny drift (<= 250ms)', () {
      final decision = SyncDriftMath.decideCorrection(
        localPositionMs: 30000,
        targetPositionMs: 30180,
        isPlaying: true,
      );
      expect(decision.action, DriftCorrectionAction.none);
      expect(decision.targetSpeed, 1.0);
    });

    test('decideCorrection uses smooth speed nudge (1.03x / 0.97x) for moderate drift', () {
      // Local behind by 650ms -> speed up gently to 1.03x
      final behind = SyncDriftMath.decideCorrection(
        localPositionMs: 30000,
        targetPositionMs: 30650,
        isPlaying: true,
      );
      expect(behind.action, DriftCorrectionAction.softSpeedNudge);
      expect(behind.targetSpeed, 1.03);

      // Local ahead by 500ms -> slow down gently to 0.97x
      final ahead = SyncDriftMath.decideCorrection(
        localPositionMs: 30500,
        targetPositionMs: 30000,
        isPlaying: true,
      );
      expect(ahead.action, DriftCorrectionAction.softSpeedNudge);
      expect(ahead.targetSpeed, 0.97);
    });

    test('decideCorrection performs hardSeek only when drift exceeds 1800ms (or >400ms while paused)', () {
      final largePlayingDrift = SyncDriftMath.decideCorrection(
        localPositionMs: 12000,
        targetPositionMs: 15500,
        isPlaying: true,
      );
      expect(largePlayingDrift.action, DriftCorrectionAction.hardSeek);
      expect(largePlayingDrift.targetSpeed, 1.0);

      final pausedAligned = SyncDriftMath.decideCorrection(
        localPositionMs: 12000,
        targetPositionMs: 12200,
        isPlaying: false,
      );
      expect(pausedAligned.action, DriftCorrectionAction.none);

      final pausedDesynced = SyncDriftMath.decideCorrection(
        localPositionMs: 12000,
        targetPositionMs: 12900,
        isPlaying: false,
      );
      expect(pausedDesynced.action, DriftCorrectionAction.hardSeek);
    });
  });
}

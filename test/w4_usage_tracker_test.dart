import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/features/settings/usage_screen.dart';
import 'package:dodroide/features/usage/usage_models.dart';

void main() {
  group('W4 · usage accounting', () {
    test('a first call creates today\'s entry', () {
      final at = DateTime(2026, 12, 24, 15, 51);
      final log = const UsageLog().record(
        provider: 'provider-a',
        model: 'gpt-x',
        promptTokens: 120,
        completionTokens: 40,
        at: at,
      );

      expect(log.days, hasLength(1));
      expect(log.days.single.date, '2026-12-24');
      expect(log.totalTokens, 160);
      expect(log.totalCalls, 1);
    });

    test('repeat calls to one model merge into a single row', () {
      final at = DateTime(2026, 12, 24);
      var log = const UsageLog();
      for (var i = 0; i < 3; i++) {
        log = log.record(
          provider: 'provider-a',
          model: 'gpt-x',
          promptTokens: 100,
          completionTokens: 10,
          at: at,
        );
      }
      expect(log.days.single.entries, hasLength(1));
      expect(log.days.single.entries.single.calls, 3);
      expect(log.totalTokens, 330);
    });

    test('different models stay separate rows on the same day', () {
      final at = DateTime(2026, 12, 24);
      final log = const UsageLog()
          .record(
            provider: 'provider-a',
            model: 'gpt-x',
            promptTokens: 10,
            completionTokens: 1,
            at: at,
          )
          .record(
            provider: 'provider-b',
            model: 'gpt-y',
            promptTokens: 20,
            completionTokens: 2,
            at: at,
          );
      expect(log.days.single.entries, hasLength(2));
      expect(log.byModel.first.model, 'gpt-y', reason: 'heaviest first');
      expect(log.byModel.last.model, 'gpt-x');
    });

    test('the same model on two providers is counted separately', () {
      final at = DateTime(2026, 12, 24);
      final log = const UsageLog()
          .record(
            provider: 'provider-a',
            model: 'shared',
            promptTokens: 10,
            completionTokens: 0,
            at: at,
          )
          .record(
            provider: 'provider-b',
            model: 'shared',
            promptTokens: 10,
            completionTokens: 0,
            at: at,
          );
      expect(log.byModel, hasLength(2));
    });

    test('calls land on their own calendar day', () {
      final log = const UsageLog()
          .record(
            provider: 'p',
            model: 'm',
            promptTokens: 10,
            completionTokens: 0,
            at: DateTime(2026, 12, 23),
          )
          .record(
            provider: 'p',
            model: 'm',
            promptTokens: 20,
            completionTokens: 0,
            at: DateTime(2026, 12, 24),
          );
      expect(log.days, hasLength(2));
      expect(log.dayFor('2026-12-23').totalTokens, 10);
      expect(log.dayFor('2026-12-24').totalTokens, 20);
      // byModel merges across days.
      expect(log.byModel.single.totalTokens, 30);
    });

    test('tokensInLastDays covers a rolling window including today', () {
      final now = DateTime(2026, 12, 24);
      var log = const UsageLog();
      for (var i = 0; i < 10; i++) {
        log = log.record(
          provider: 'p',
          model: 'm',
          promptTokens: 100,
          completionTokens: 0,
          at: now.subtract(Duration(days: i)),
        );
      }
      expect(log.tokensInLastDays(1, now: now), 100);
      expect(log.tokensInLastDays(7, now: now), 700);
      expect(log.tokensInLastDays(30, now: now), 1000);
    });

    test('a day with no data reports zero rather than throwing', () {
      expect(const UsageLog().dayFor('2026-01-01').totalTokens, 0);
      expect(const UsageLog().tokensInLastDays(7), 0);
      expect(const UsageLog().isEmpty, isTrue);
    });

    test('old days are dropped past the retention window', () {
      final now = DateTime(2026, 12, 24);
      var log = const UsageLog();
      for (var i = 0; i < UsageLog.retainedDays + 25; i++) {
        log = log.record(
          provider: 'p',
          model: 'm',
          promptTokens: 1,
          completionTokens: 0,
          at: now.subtract(Duration(days: i)),
        );
      }
      expect(log.days, hasLength(UsageLog.retainedDays));
      // The newest day survives, the oldest is gone.
      expect(log.dayFor('2026-12-24').totalTokens, 1);
      expect(
        log.days.map((d) => d.date),
        isNot(contains(UsageLog.dateKey(now.subtract(const Duration(days: 80))))),
      );
    });

    test('prompt and completion totals are tracked apart', () {
      final log = const UsageLog().record(
        provider: 'p',
        model: 'm',
        promptTokens: 900,
        completionTokens: 100,
        at: DateTime(2026, 12, 24),
      );
      final day = log.dayFor('2026-12-24');
      expect(day.promptTokens, 900);
      expect(day.completionTokens, 100);
      expect(day.totalTokens, 1000);
    });

    test('the log round-trips through JSON', () {
      final at = DateTime(2026, 12, 24);
      final original = const UsageLog()
          .record(
            provider: 'provider-a',
            model: 'gpt-x',
            promptTokens: 120,
            completionTokens: 40,
            at: at,
          )
          .record(
            provider: 'provider-b',
            model: 'gpt-y',
            promptTokens: 7,
            completionTokens: 3,
            at: at.subtract(const Duration(days: 1)),
          );

      final restored = UsageLog.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(restored.totalTokens, original.totalTokens);
      expect(restored.totalCalls, original.totalCalls);
      expect(restored.days, hasLength(2));
      expect(restored.byModel.first.model, 'gpt-x');
    });

    test('a malformed log decodes to empty instead of throwing', () {
      expect(UsageLog.fromJson(const {}).isEmpty, isTrue);
      expect(UsageLog.fromJson(const {'days': 'nope'}).isEmpty, isTrue);
      expect(
        UsageLog.fromJson(const {
          'days': [
            {'no date': true},
            'garbage',
          ],
        }).isEmpty,
        isTrue,
      );
    });

    test('entries missing a provider or model are dropped on load', () {
      final log = UsageLog.fromJson(const {
        'days': [
          {
            'date': '2026-12-24',
            'entries': [
              {'provider': 'p', 'model': 'm', 'promptTokens': 5},
              {'model': 'orphan'},
            ],
          },
        ],
      });
      expect(log.days.single.entries, hasLength(1));
      expect(log.totalTokens, 5);
    });

    test('ranked orders a day heaviest first', () {
      final at = DateTime(2026, 12, 24);
      final log = const UsageLog()
          .record(
            provider: 'p',
            model: 'small',
            promptTokens: 5,
            completionTokens: 0,
            at: at,
          )
          .record(
            provider: 'p',
            model: 'big',
            promptTokens: 500,
            completionTokens: 0,
            at: at,
          );
      expect(log.dayFor('2026-12-24').ranked.first.model, 'big');
    });
  });

  group('W4 · usage formatting', () {
    test('thousands separators', () {
      expect(UsageScreen.formatTokens(0), '0');
      expect(UsageScreen.formatTokens(42), '42');
      expect(UsageScreen.formatTokens(999), '999');
      expect(UsageScreen.formatTokens(1000), '1,000');
      expect(UsageScreen.formatTokens(12345), '12,345');
      expect(UsageScreen.formatTokens(1234567), '1,234,567');
    });

    test('negatives keep their sign', () {
      expect(UsageScreen.formatTokens(-1500), '-1,500');
    });
  });
}

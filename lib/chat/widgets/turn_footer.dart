import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../ide/ide_hover.dart';
import '../../ide/ide_notifications.dart';
import '../../ide/ide_spinning.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_theme.dart';
import '../../theme/codicons.dart';
import '../../usage/usage_prices.dart';
import '../chat_models.dart';
import '../message_times.dart';
import 'agent_step.dart';
import 'copy_button.dart';
import 'hover_builder.dart';
import 'message_time.dart';
import 'rolling_text.dart';
import '../selection/chat_selection.dart';

/// Lucide's icons the footer uses.
const _zapIcon = 'assets/icons/lucide-zap.svg';
const _clockIcon = 'assets/icons/lucide-clock.svg';
const _arrowDownIcon = 'assets/icons/lucide-arrow-down.svg';
const _forkIcon = 'assets/icons/lucide-split.svg';

/// Whether the turn under way has its line of figures (`chat.liveTurnStats`),
/// on unless set to false. A finished turn's figures always show.
abstract final class LiveTurnStatsSetting {
  static const settingKey = 'chat.liveTurnStats';

  /// Written when off; on, the setting is left out.
  static const off = false;

  /// On unless set to false.
  static bool enabled(Object? setting) => setting != false;

  /// The setting as it is now, and what tells it changed; main() points
  /// them at settings.json.
  static bool Function() current = () => true;
  static Listenable? changes;
}

/// Under a finished turn: a button to copy its answer, one to run it again
/// (the last, stopped or failed), one to fork the conversation from there and
/// one to put it in Chinese, then, faint, how long the turn took, how fast
/// the model wrote, what it cost, the tokens it used and when it ended (for
/// the prompt cache, which lasts a while from the last request), as far as
/// known. Out of the history's selection.
///
/// Under a turn under way ([live]), the last of all: how long the turn has
/// taken ([since] its start), how fast the model writes (as last sampled)
/// and the tokens it has written so far, from the line's start, its
/// figures rolling as they change.
///
/// The time first and the tokens last, either way.
class TurnFooter extends StatelessWidget {
  const TurnFooter({
    super.key,
    this.answer,
    this.onRetry,
    this.onFork,
    this.at,
    this.worked,
    this.usage,
    this.endedAt,
    this.cost,
    this.live,
    this.since,
    this.translated = false,
    this.onTranslate,
  });

  /// What the copy button copies; no button when null.
  final String? answer;

  /// Runs the turn again from its message, as sent (#1251): the last turn,
  /// stopped or failed, perhaps on another model now; no button when null.
  final VoidCallback? onRetry;

  /// Copies the conversation up to the end of this turn into a new one;
  /// no button when null.
  final VoidCallback? onFork;

  /// When this turn's reply finished, shown when [MessageTimes.shown] is on.
  final DateTime? at;
  final Duration? worked;
  final TurnUsage? usage;
  final DateTime? endedAt;

  /// Whether the answer shows translated (see [onTranslate]).
  final bool translated;

  /// Translates the answer into Chinese, or puts back the model's own
  /// words; no button when null.
  final Future<void> Function()? onTranslate;

  /// What this turn's kept calls cost at the current model prices
  /// ([UsagePrices]). Takes precedence over [TurnUsage.costUsd] when present.
  final UsageCost? cost;

  /// What the turn under way has written so far, and how fast.
  final TurnOutput? live;

  /// When the turn under way began.
  final DateTime? since;

  /// "$0.42", "$0.0031": two figures past the first that is not 0, at
  /// least two decimals.
  static String formatCost(double usd) {
    if (usd >= 1 || usd == 0) return '\$${usd.toStringAsFixed(2)}';
    var digits = 2;
    while (digits < 6 && usd < math.pow(10, 1 - digits)) {
      digits++;
    }
    return '\$${usd.toStringAsFixed(digits)}';
  }

  /// When a turn ended, as of [now]: `14:32` today, `10-20 14:32` another
  /// day this year, `2025-10-20 14:32` before; [seconds] adds them
  /// (`14:32:05`).
  static String formatEnded(
    DateTime at, {
    DateTime? now,
    bool seconds = false,
  }) {
    final local = at.toLocal();
    final today = (now ?? DateTime.now()).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final time =
        '${two(local.hour)}:${two(local.minute)}'
        '${seconds ? ':${two(local.second)}' : ''}';
    if (local.year != today.year) {
      return '${local.year}-${two(local.month)}-${two(local.day)} $time';
    }
    if (local.month != today.month || local.day != today.day) {
      return '${two(local.month)}-${two(local.day)} $time';
    }
    return time;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = this.live;
    if (live == null) {
      final onRetry = this.onRetry;
      final onFork = this.onFork;
      final at = this.at;
      Widget buildFinished(bool showTime) {
        final items = [
          if (answer != null || onRetry != null || onFork != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                if (answer case final answer?)
                  CopyButton(text: answer, tooltip: l10n.turnCopy),
                if (onRetry != null) _RetryButton(onTap: onRetry),
                if (onFork != null) _ForkButton(onTap: onFork),
                if (answer != null && onTranslate != null)
                  _TranslateButton(translated: translated, onTap: onTranslate!),
              ],
            ),
          if (showTime && at != null) MessageTimeLabel(at: at, fontSize: 12),
          ..._stats(l10n),
        ];
        if (items.isEmpty) return const SizedBox.shrink();
        return _padded(_line(items));
      }

      if (at == null) return buildFinished(false);
      return ListenableBuilder(
        listenable: MessageTimes.shown,
        builder: (context, _) => buildFinished(MessageTimes.shown.value),
      );
    }
    // Turned off in settings: no line at all.
    return ListenableBuilder(
      listenable: LiveTurnStatsSetting.changes ?? Listenable.merge(const []),
      builder: (context, _) => LiveTurnStatsSetting.current()
          ? _padded(_LiveStats(output: live, since: since))
          : const SizedBox.shrink(),
    );
  }

  static Widget _padded(Widget line) => ChatUnselectable(
    child: Padding(padding: const EdgeInsets.only(top: 6), child: line),
  );

  /// [items] in a line, going on to the next where a narrow conversation
  /// (beside the side panel) has not the room.
  static Widget _line(List<Widget> items) => Wrap(
    spacing: 12,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: items,
  );

  String? _costText() {
    if (cost case final priced?) {
      if (priced.text case final text?) return text;
      // Calls were recorded for this turn but none are priced yet: avoid
      // showing a misleading $0.00 from a CLI unfamiliar with the model.
      if (usage?.costUsd case final usd? when usd > 0) {
        return formatCost(usd);
      }
      return null;
    }
    if (usage?.costUsd case final usd?) return formatCost(usd);
    return null;
  }

  List<Widget> _stats(AppLocalizations l10n) {
    final speed = usage?.tokensPerSecond;
    final costText = _costText();
    final tokens = usage?.totalTokens;
    return [
      if (worked case final worked?)
        _Stat(
          icon: _clockIcon,
          text: AgentStep.formatDuration(worked, l10n: l10n),
          hint: l10n.turnDurationHint,
        ),
      if (speed != null)
        _Stat(
          icon: _zapIcon,
          text: l10n.turnSpeed(speed.toStringAsFixed(2)),
          hint: l10n.turnSpeedHint,
        ),
      if (costText != null) _Stat(text: costText, hint: l10n.turnCostHint),
      if (tokens != null && tokens > 0)
        _Stat(
          text: l10n.turnTokens(AgentStep.formatTokens(tokens, decimals: 2)),
          hint: l10n.turnTokensHint(
            AgentStep.formatTokens(usage?.inputTokens ?? 0),
            AgentStep.formatTokens(usage?.outputTokens ?? 0),
          ),
        ),
      if (endedAt case final endedAt?)
        _Stat(
          text: l10n.turnEnded(formatEnded(endedAt)),
          hint: l10n.turnEndedHint(formatEnded(endedAt, seconds: true)),
        ),
    ];
  }
}

/// The turn under way's figures, changing as it goes, all as wide and
/// rolling: the line keeps still. The speed to two decimals; the time
/// counted on each second.
class _LiveStats extends StatefulWidget {
  const _LiveStats({required this.output, this.since});

  final TurnOutput output;
  final DateTime? since;

  @override
  State<_LiveStats> createState() => _LiveStatsState();
}

class _LiveStatsState extends State<_LiveStats> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(_LiveStats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.since != oldWidget.since) _follow();
  }

  /// Rebuilt as each second of the turn's comes.
  void _follow() {
    _ticker?.cancel();
    _ticker = null;
    final since = widget.since;
    if (since == null) return;
    final past = DateTime.now().difference(since).inMilliseconds % 1000;
    _ticker = Timer(Duration(milliseconds: 1000 - past), () {
      if (!mounted) return;
      setState(() {});
      _follow();
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final output = widget.output;
    final speed = output.tokensPerSecond;
    final estimated = speed == null ? output.estimatedTokensPerSecond : null;
    final since = widget.since;
    final tokens = output.tokens;
    return TurnFooter._line([
      if (since != null)
        _Stat(
          icon: _clockIcon,
          text: AgentStep.formatDuration(
            _nonNegative(DateTime.now().difference(since)),
            l10n: l10n,
          ),
          hint: l10n.turnDurationHint,
          live: true,
        ),
      if (speed != null)
        _Stat(
          icon: _zapIcon,
          text: l10n.turnSpeed(speed.toStringAsFixed(2)),
          hint: l10n.turnSpeedLiveHint,
          live: true,
        )
      else if (estimated != null)
        _Stat(
          icon: _zapIcon,
          text: l10n.turnSpeed('~${estimated.toStringAsFixed(1)}'),
          hint: l10n.turnSpeedEstimatedHint,
          live: true,
        ),
      if (tokens > 0)
        _Stat(
          icon: _arrowDownIcon,
          text: l10n.turnTokens(AgentStep.formatTokens(tokens, decimals: 2)),
          hint: l10n.turnOutputTokensHint,
          live: true,
        ),
    ]);
  }

  static Duration _nonNegative(Duration time) =>
      time.isNegative ? Duration.zero : time;
}

/// A faint icon beside the copy button, as it is: forks the conversation
/// from the end of the turn.
class _ForkButton extends StatelessWidget {
  const _ForkButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IdeHover(
      message: context.l10n.turnFork,
      child: HoverBuilder(
        cursor: SystemMouseCursors.click,
        builder: (context, hovered) => GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: hovered ? AppColors.hover : null,
              borderRadius: BorderRadius.circular(4),
            ),
            child: SvgPicture.asset(
              _forkIcon,
              width: 13,
              height: 13,
              colorFilter: ColorFilter.mode(
                hovered ? AppColors.text : AppColors.textFaint,
                BlendMode.srcIn,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A faint icon beside the copy button, as the fork's: runs the turn again.
class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IdeHover(
      message: context.l10n.turnRetry,
      child: HoverBuilder(
        cursor: SystemMouseCursors.click,
        builder: (context, hovered) => GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: hovered ? AppColors.hover : null,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(
              Codicons.refresh,
              size: 13,
              color: hovered ? AppColors.text : AppColors.textFaint,
            ),
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    this.icon,
    required this.text,
    required this.hint,
    this.live = false,
  });

  final String? icon;
  final String text;
  final String hint;

  /// Changing as one looks: its figures as wide, and rolling.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.textFaint;
    return IdeHover(
      message: hint,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final icon?) ...[
            SvgPicture.asset(
              icon,
              width: 12,
              height: 12,
              colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
            ),
            const SizedBox(width: 4),
          ],
          // Not monospaced: its 1 would stand apart from the icon.
          if (live)
            RollingText(
              text,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            )
          else
            Text(text, style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }
}

/// Turns the answer into Chinese, or back into the model's own words (see
/// [TurnFooter.onTranslate]): a globe, spinning while the auxiliary model
/// answers.
class _TranslateButton extends StatefulWidget {
  const _TranslateButton({required this.translated, required this.onTap});

  final bool translated;
  final Future<void> Function() onTap;

  @override
  State<_TranslateButton> createState() => _TranslateButtonState();
}

class _TranslateButtonState extends State<_TranslateButton> {
  bool _busy = false;

  Future<void> _translate() async {
    if (_busy) return;
    final l10n = context.l10n;
    final notifications = IdeNotificationsScope.maybeOf(context);
    setState(() => _busy = true);
    try {
      await widget.onTap();
    } on Object catch (error) {
      notifications?.notify(
        IdeSeverity.error,
        l10n.turnTranslateFailed('$error'),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = widget.translated;
    final icon = Icon(
      Codicons.globe,
      size: 13,
      color: _busy || active ? AppColors.text : AppColors.textFaint,
    );
    return IdeHover(
      message: _busy
          ? l10n.turnTranslating
          : active
          ? l10n.turnShowOriginal
          : l10n.turnTranslate,
      child: HoverBuilder(
        cursor: active || !_busy
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        builder: (context, hovered) => GestureDetector(
          onTap: _busy ? null : () => unawaited(_translate()),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: hovered ? AppColors.hover : null,
              borderRadius: BorderRadius.circular(4),
            ),
            child: hovered && !_busy
                ? Icon(Codicons.globe, size: 13, color: AppColors.text)
                : _busy
                ? IdeSpinning(icon)
                : icon,
          ),
        ),
      ),
    );
  }
}

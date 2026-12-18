import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';

import '../badges/badge_earned.dart';
import '../community/course_space_screen.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../volt_badges.dart';
import 'package:voltsim/widgets/volt_mascot.dart';
import 'lesson_complete_screen.dart';
import 'lesson_image.dart';
import 'lesson_models.dart';
import 'lesson_ui.dart';
import 'live_sim_window.dart';
import 'package:voltsim/voltSim/sound_service.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart';

enum _Phase { answering, correct, wrong }

const int kStartingHearts = 5;

/// Plays a [Lesson] step by step: hearts, progress bar, live VoltSim windows,
/// the four question types, mascot feedback sheets, recap and completion.
class LessonPlayerScreen extends StatefulWidget {
  const LessonPlayerScreen({
    super.key,
    required this.lesson,
    this.preview = false,
    this.startAt = 0,
    this.previewOutcome,
    this.embedded = false,
  });

  final Lesson lesson;

  /// Admin preview: nothing is saved and no XP is awarded.
  final bool preview;
  final int startAt;

  /// Preview only: jump straight to the correct (true) / incorrect (false)
  /// feedback sheet for the starting step.
  final bool? previewOutcome;

  /// Admin step editor: the player is shown inside another screen, so the
  /// close button and the final CONTINUE must not pop or replace routes.
  final bool embedded;

  @override
  State<LessonPlayerScreen> createState() => _LessonPlayerScreenState();
}

class _LessonPlayerScreenState extends State<LessonPlayerScreen> {
  late int _idx = widget.startAt.clamp(0, widget.lesson.steps.length - 1);
  int _hearts = kStartingHearts;
  int _answered = 0;
  int _correctCount = 0;

  /// Assessment marks earned so far (out of [kAssessmentMarks]).
  double _score = 0;
  int _streak = 0;
  int _bestStreak = 0;
  _Phase _phase = _Phase.answering;
  DateTime _startedAt = DateTime.now();

  // Swipe navigation: steps the learner has finished, whether the current
  // step is being revisited (read-only), and the last slide direction.
  final Set<int> _completed = {};
  bool _reviewing = false;
  int _slideDir = 1;

  // Per-step answer state.
  int? _choice;
  final Set<int> _multi = {};
  String? _placed;

  // Build-a-circuit steps: the checked result of the learner's last
  // submitted circuit, and whether it is being checked right now.
  CircuitTaskResult? _taskResult;
  bool _grading = false;

  bool get _assessment => widget.lesson.assessment;

  LessonStep get _step => widget.lesson.steps[_idx];
  int get _total => widget.lesson.steps.length;

  @override
  void initState() {
    super.initState();
    final outcome = widget.previewOutcome;
    if (outcome != null && _step.type.isQuestion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _fillAnswer(correct: outcome);
        _check();
      });
    }
  }

  void _resetStepState() {
    _choice = null;
    _multi.clear();
    _placed = null;
    _taskResult = null;
    _grading = false;
    _phase = _Phase.answering;
  }

  void _fillAnswer({required bool correct}) =>
      setState(() => _applyAnswer(correct: correct));

  void _applyAnswer({required bool correct}) {
    final s = _step;
    {
      switch (s.type) {
        case StepType.multipleChoice:
          if (correct) {
            _choice = s.correct.isEmpty ? 0 : s.correct.first;
          } else {
            _choice = List.generate(s.options.length, (i) => i)
                .firstWhere((i) => !s.correct.contains(i), orElse: () => 0);
          }
        case StepType.multiSelect:
          _multi.clear();
          if (correct) {
            _multi.addAll(s.correct);
          } else {
            final wrong = List.generate(s.options.length, (i) => i)
                .where((i) => !s.correct.contains(i));
            _multi.addAll(wrong.isEmpty ? <int>[] : [wrong.first]);
          }
        case StepType.fillBlank:
          _placed = correct
              ? s.answer
              : s.tokens.firstWhere((t) => t != s.answer, orElse: () => '');
        case StepType.circuitTask:
          _taskResult = CircuitTaskResult.fake(
            s.task ?? CircuitTaskSpec(),
            pass: correct,
          );
        default:
          break;
      }
    }
  }

  bool get _canCheck {
    switch (_step.type) {
      case StepType.multipleChoice:
        return _choice != null;
      case StepType.multiSelect:
        return _multi.isNotEmpty;
      case StepType.fillBlank:
        return _placed != null && _placed!.isNotEmpty;
      case StepType.circuitTask:
        return _taskResult != null && !_grading;
      default:
        return true;
    }
  }

  bool _isCorrect() {
    final s = _step;
    switch (s.type) {
      case StepType.multipleChoice:
        return s.correct.isNotEmpty && _choice == s.correct.first;
      case StepType.multiSelect:
        return _multi.length == s.correct.toSet().length &&
            _multi.containsAll(s.correct);
      case StepType.fillBlank:
        return (_placed ?? '').trim() == s.answer.trim();
      case StepType.circuitTask:
        return _taskResult?.passed ?? false;
      default:
        return true;
    }
  }

  void _check() {
    if (!_canCheck || _phase != _Phase.answering) return;
    final ok = _isCorrect();
    SoundService.instance.play(ok ? Sfx.correct : Sfx.wrong);
    setState(() {
      _answered++;
      if (ok) {
        _correctCount++;
        if (_assessment) _score += widget.lesson.stepMarks[_idx];
        _streak++;
        if (_streak > _bestStreak) _bestStreak = _streak;
        _phase = _Phase.correct;
      } else {
        _streak = 0;
        if (_hearts > 0 && !_assessment) _hearts--;
        _phase = _Phase.wrong;
      }
    });
  }

  Future<void> _continue() async {
    if (_reviewing) {
      // Revisiting a finished step: just move on, nothing is re-scored.
      if (_idx + 1 >= _total) return;
      _goTo(_idx + 1);
      return;
    }
    if (_phase == _Phase.wrong && _hearts == 0 && !widget.preview) {
      await _outOfHearts();
      return;
    }
    if (_step.type == StepType.recap || _idx + 1 >= _total) {
      await _finish();
      return;
    }
    _completed.add(_idx);
    _goTo(_idx + 1);
  }

  /// Shows step [i]. A step already finished opens read-only, with its
  /// correct answer filled in.
  void _goTo(int i) {
    if (i < 0 || i >= _total) return;
    setState(() {
      _slideDir = i >= _idx ? 1 : -1;
      _idx = i;
      _resetStepState();
      _reviewing = _completed.contains(i);
      if (_reviewing && _step.type.isQuestion) {
        _applyAnswer(correct: true);
        _phase = _Phase.correct;
      }
    });
  }

  /// True when the learner has met this step's criteria, so swiping
  /// forward is allowed: content steps once seen, questions once answered.
  bool get _canGoForward {
    if (_reviewing) return _idx + 1 < _total;
    if (_idx + 1 >= _total || _step.type == StepType.recap) return false;
    if (_phase == _Phase.wrong && _hearts == 0 && !widget.preview) {
      return false;
    }
    return !_step.type.isQuestion || _phase != _Phase.answering;
  }

  void _onSwipe(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < 250) return;
    if (v < 0) {
      // Swipe left: next page.
      if (_canGoForward) {
        _continue();
      } else if (!_reviewing &&
          _step.type.isQuestion &&
          _phase == _Phase.answering) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context).lessonAnswerToMove),
            duration: const Duration(milliseconds: 1400),
          ));
      }
    } else {
      // Swipe right: previous page.
      if (_idx == 0) return;
      if (_phase == _Phase.wrong && _hearts == 0 && !widget.preview) return;
      // An answered question counts as done, so it is not scored twice.
      if (_step.type.isQuestion && _phase != _Phase.answering) {
        _completed.add(_idx);
      }
      _goTo(_idx - 1);
    }
  }

  Future<void> _outOfHearts() async {
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: Text(AppLocalizations.of(ctx).lessonOutOfHeartsTitle),
        content: Text(
          AppLocalizations.of(ctx).lessonOutOfHeartsBody,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppLocalizations.of(ctx).lessonLeave),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppLocalizations.of(ctx).lessonTryAgain),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (retry == true) {
      _restart();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _restart() {
    setState(() {
      _idx = 0;
      _hearts = kStartingHearts;
      _answered = 0;
      _correctCount = 0;
      _score = 0;
      _streak = 0;
      _bestStreak = 0;
      _startedAt = DateTime.now();
      _completed.clear();
      _reviewing = false;
      _slideDir = -1;
      _resetStepState();
    });
  }

  /// Assessment below the pass mark: show the score and offer a retry.
  Future<void> _assessmentFailed(int percent) async {
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: Text(AppLocalizations.of(ctx).lessonNotPassedTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$percent%',
              style: const TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w900,
                color: LessonColors.wrong,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppLocalizations.of(ctx).lessonNotPassedBody(percent, widget.lesson.passMark),
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppLocalizations.of(ctx).lessonLeave),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(AppLocalizations.of(ctx).lessonTryAgain),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (retry == true) {
      _restart();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _finish() async {
    if (widget.embedded) return;
    final lesson = widget.lesson;
    if (lesson.assessment) {
      final total = lesson.questionCount;
      final percent = total == 0 ? 100 : _score.round().clamp(0, 100);
      final passed = percent >= lesson.passMark;
      if (!widget.preview && lesson.id != null) {
        try {
          await VoltRepository.recordAssessmentAttempt(
            lesson.id!,
            // Marks out of 100 (see volt_assessment_scoring.sql).
            correct: percent,
            total: 100,
          );
        } catch (_) {
          // Not fatal for a fail; a pass that can't be recorded shows up as
          // a save error from complete_lesson below.
        }
      }
      if (!mounted) return;
      if (!passed) {
        await _assessmentFailed(percent);
        return;
      }
    }
    LessonReward? reward;
    String? saveError;
    List<VoltBadge> newBadges = const [];
    if (!widget.preview && lesson.id != null) {
      try {
        final before = await snapshotEarnedBadges();
        reward = await VoltRepository.completeLesson(lesson.id!);
        newBadges = newlyEarnedBadges(before, await snapshotEarnedBadges());
      } catch (e) {
        // Still celebrate, but tell the learner their progress was NOT saved
        // (it used to fail silently, which looked like missing XP).
        saveError = _saveErrorText(e);
      }
    }
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => LessonCompleteScreen(
          lesson: lesson,
          correct: _correctCount,
          total: _answered,
          duration: DateTime.now().difference(_startedAt),
          bestStreak: _bestStreak,
          preview: widget.preview,
          reward: reward,
          saveError: saveError,
          newBadges: newBadges,
        ),
      ),
    );
  }

  String _saveErrorText(Object e) {
    final s = e.toString();
    if (s.contains('previous lessons are not complete')) {
      return AppLocalizations.of(context).lessonSaveErrPrevious;
    }
    if (s.contains('assessment not passed')) {
      return AppLocalizations.of(context).lessonSaveErrAssessment;
    }
    if (s.contains('not published')) {
      return AppLocalizations.of(context).lessonSaveErrUnpublished;
    }
    if (s.contains('SocketException') || s.contains('ClientException')) {
      return AppLocalizations.of(context).lessonSaveErrOffline;
    }
    return AppLocalizations.of(context).lessonSaveErrGeneric;
  }

  Future<void> _confirmQuit() async {
    if (widget.embedded) return;
    final quit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: Text(AppLocalizations.of(ctx).lessonQuitTitle),
        content: Text(
          AppLocalizations.of(ctx).lessonQuitBody,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppLocalizations.of(ctx).lessonKeepGoing),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              AppLocalizations.of(ctx).lessonQuit,
              style: const TextStyle(color: LessonColors.wrong),
            ),
          ),
        ],
      ),
    );
    if (quit == true && mounted) Navigator.of(context).pop();
  }

  void _showHint() {
    final hint = _step.hint.trim();
    if (hint.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: LessonColors.deep,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const VoltMascot(size: 56, emotion: VoltEmotion.curious),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: LessonColors.card,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: RichLessonText(hint, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showExplanation() {
    final text = _step.explanation.trim();
    if (text.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: LessonColors.deep,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const VoltMascot(size: 56, emotion: VoltEmotion.curious),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: LessonColors.card,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: RichLessonText(text, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===================================================================
  // BUILD
  // ===================================================================

  @override
  Widget build(BuildContext context) {
    final recap = _step.type == StepType.recap;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmQuit();
      },
      child: Scaffold(
        backgroundColor: LessonColors.screen,
        body: SafeArea(
          child: Column(
            children: [
              _header(),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: widget.embedded ? null : _onSwipe,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      final incoming = child.key == ValueKey('step-$_idx');
                      final from = Offset(
                          (incoming ? 1.0 : -1.0) * _slideDir * 0.25, 0);
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween(begin: from, end: Offset.zero)
                              .animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: SingleChildScrollView(
                      key: ValueKey('step-$_idx'),
                      padding: const EdgeInsets.only(top: 24, bottom: 16),
                      child: recap ? _recapBody() : _stepBody(),
                    ),
                  ),
                ),
              ),
              _bottom(),
            ],
          ),
        ),
      ),
    );
  }

  // ---- header ------------------------------------------------------

  Widget _header() {
    final done = _idx + (_phase == _Phase.correct ? 1 : 0);
    final fraction = _total == 0 ? 0.0 : (done / _total).clamp(0.0, 1.0);
    final onStreak = _streak >= 3;
    // No hints during an assessment.
    final showHint = !_assessment &&
        _step.hint.trim().isNotEmpty &&
        _phase == _Phase.answering;
    // Real learners only: not the admin preview / step-editor player.
    final showAsk = !_assessment &&
        !widget.preview &&
        !widget.embedded &&
        widget.lesson.id != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                IconButton(
                  tooltip: AppLocalizations.of(context).lessonCloseTooltip,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 26,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: _confirmQuit,
                ),
                // The right-hand group scales down instead of overflowing in a
                // narrow window (the step previewer, small phones).
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                if (showAsk)
                  GestureDetector(
                    onTap: () => openLessonDiscussion(
                      context,
                      lessonId: widget.lesson.id!,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: LessonColors.line,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.forum_outlined,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            showHint ? AppLocalizations.of(context).lessonAsk : AppLocalizations.of(context).lessonAskInCommunity,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (showHint)
                  GestureDetector(
                    onTap: _showHint,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      margin: const EdgeInsets.only(right: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: LessonColors.line,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            AppLocalizations.of(context).lessonHint,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_assessment)
                  _ScoreChip(
                    score: _score,
                    passMark: widget.lesson.passMark,
                  )
                else ...[
                  const Icon(
                    Icons.favorite_rounded,
                    size: 24,
                    color: LessonColors.heart,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$_hearts',
                    style: const TextStyle(
                      color: LessonColors.heart,
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          LessonProgressBar(fraction: fraction, hot: onStreak),
        ],
      ),
    );
  }

  // ---- body --------------------------------------------------------

  Widget _stepBody() {
    final s = _step;
    final children = <Widget>[];

    if (s.window != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiveSimWindow(
            key: ValueKey('window-${widget.lesson.hashCode}-$_idx'),
            spec: s.window!,
            lessonTitle: widget.lesson.title,
          ),
        ),
      );
    }

    if ((s.image ?? '').isNotEmpty && s.type != StepType.recap) {
      children.add(
        _pad(
          LessonImage(
            url: s.image!,
            caption: s.imageCaption,
            aspect: s.imageAspect,
            fit: s.imageFit,
          ),
        ),
      );
    }

    switch (s.type) {
      case StepType.intro:
        for (final p in s.body) {
          children.add(_pad(RichLessonText(p)));
        }
      case StepType.voltsim:
        if (s.prompt.isNotEmpty) children.add(_pad(RichLessonText(s.prompt)));
        for (final p in s.body) {
          children.add(_pad(RichLessonText(p)));
        }
      case StepType.multipleChoice:
        children.add(_pad(RichLessonText(s.prompt)));
        children.add(
          _pad(
            Column(
              children: [
                for (var i = 0; i < s.options.length; i++) ...[
                  ChoiceTile(
                    label: s.options[i],
                    state: _optionState(i, single: true),
                    onTap: _phase == _Phase.answering
                        ? () => setState(() => _choice = i)
                        : null,
                  ),
                  if (i != s.options.length - 1) const SizedBox(height: 14),
                ],
              ],
            ),
          ),
        );
      case StepType.multiSelect:
        children.add(_pad(RichLessonText(s.prompt)));
        if ((s.formula ?? '').isNotEmpty) {
          children.add(_formulaCard(s.formula!));
        }
        children.add(
          _pad(RichLessonText(s.instruction ?? AppLocalizations.of(context).lessonSelectAllCorrect)),
        );
        children.add(
          _pad(
            Column(
              children: [
                for (var i = 0; i < s.options.length; i++) ...[
                  ChoiceTile(
                    checkbox: true,
                    label: s.options[i],
                    state: _optionState(i, single: false),
                    onTap: _phase == _Phase.answering
                        ? () => setState(() {
                            if (!_multi.add(i)) _multi.remove(i);
                          })
                        : null,
                  ),
                  if (i != s.options.length - 1) const SizedBox(height: 14),
                ],
              ],
            ),
          ),
        );
      case StepType.fillBlank:
        children.add(_pad(RichLessonText(s.prompt)));
        children.add(_workingCard(s));
      case StepType.circuitTask:
        children.add(_pad(RichLessonText(s.prompt)));
        children.add(_pad(_taskCard(s)));
      case StepType.recap:
        break;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          children[i],
          if (i != children.length - 1) const SizedBox(height: 20),
        ],
      ],
    );
  }

  // ---- build-a-circuit ------------------------------------------------

  Future<void> _openBuilder() async {
    final s = _step;
    final spec = s.task ?? CircuitTaskSpec();
    Map<String, dynamic>? submitted;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltSimScreen(
          initialCircuit: _taskResult?.circuit ?? spec.start,
          lessonTitle: widget.lesson.title,
          saveToLessonLabel: AppLocalizations.of(context).lessonSubmitCircuit,
          lockSettings: spec.lockSettings,
          onSaveToLesson: (json) => submitted = json,
        ),
      ),
    );
    final circuit = submitted;
    if (circuit == null || !mounted) return;
    setState(() => _grading = true);
    final result = await gradeCircuit(spec, circuit);
    if (!mounted) return;
    setState(() {
      _taskResult = result;
      _grading = false;
    });
  }

  /// The task list, the learner's submission and the build button. Results
  /// per requirement are only revealed after CHECK.
  Widget _taskCard(LessonStep s) {
    final spec = s.task ?? CircuitTaskSpec();
    final r = _taskResult;
    final revealed = _phase != _Phase.answering && r != null;
    final canEdit = _phase == _Phase.answering && !_reviewing;

    Widget row(TaskCheck c, TaskCheckOutcome? o) {
      final IconData icon;
      final Color color;
      if (!revealed || o == null) {
        icon = Icons.radio_button_unchecked_rounded;
        color = AppColors.textMuted;
      } else if (o.passed) {
        icon = Icons.check_circle_rounded;
        color = AppColors.accent;
      } else {
        icon = Icons.cancel_rounded;
        color = LessonColors.wrong;
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.describe(),
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (revealed && o != null && o.detail.isNotEmpty)
                    Text(
                      o.detail,
                      style: TextStyle(
                        fontSize: 13,
                        color: o.passed
                            ? AppColors.textSecondary
                            : LessonColors.wrong,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: LessonColors.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppLocalizations.of(context).lessonCircuitMust,
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 1,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < spec.checks.length; i++)
            row(
              spec.checks[i],
              r != null && i < r.outcomes.length ? r.outcomes[i] : null,
            ),
          if (revealed && r?.problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                r!.problem!,
                style: const TextStyle(color: LessonColors.wrong, fontSize: 13),
              ),
            ),
          const SizedBox(height: 12),
          if (_grading)
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text(
                  'Running your circuit…',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ],
            )
          else if (canEdit)
            OutlinedButton.icon(
              onPressed: _openBuilder,
              icon: Icon(
                r == null ? Icons.construction_rounded : Icons.edit_rounded,
              ),
              label: Text(
                r == null
                    ? AppLocalizations.of(context).lessonBuildInVoltSim
                    : AppLocalizations.of(context).lessonEditCircuit(r.partCount),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: AppColors.blue,
                side: const BorderSide(color: AppColors.blue, width: 2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pad(Widget child) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: child);

  ChoiceState _optionState(int i, {required bool single}) {
    final s = _step;
    final selected = single ? _choice == i : _multi.contains(i);
    if (_phase == _Phase.answering) {
      return selected ? ChoiceState.selected : ChoiceState.idle;
    }
    final isCorrect = s.correct.contains(i);
    if (isCorrect) return ChoiceState.correct;
    if (selected) return ChoiceState.wrong;
    return ChoiceState.idle;
  }

  Widget _formulaCard(String formula) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      decoration: BoxDecoration(
        color: LessonColors.deep,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppLocalizations.of(context).lessonFormula,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13,
              color: Color(0xFF8FA3B8),
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            formula,
            style: const TextStyle(
              fontFamily: kMono,
              fontSize: 19,
              height: 1.7,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// The fill-in-the-blank working: lines of mono text, {{blank}} is a box.
  Widget _workingCard(LessonStep s) {
    final done = _phase != _Phase.answering;
    final ok = _isCorrect();
    final boxBorder = !done
        ? LessonColors.line
        : ok
        ? AppColors.accent
        : LessonColors.wrong;
    Widget blank() => GestureDetector(
      onTap: _phase == _Phase.answering
          ? () => setState(() => _placed = null)
          : null,
      child: Container(
        constraints: const BoxConstraints(minWidth: 52),
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: LessonColors.card,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: boxBorder, width: 2),
        ),
        child: Text(
          _placed ?? '',
          style: const TextStyle(
            fontFamily: kMono,
            fontSize: 19,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );

    return Container(
      width: double.infinity,
      color: LessonColors.deep,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in s.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text.rich(
                TextSpan(
                  children: [
                    for (final (i, part) in line.split('{{blank}}').indexed) ...[
                      if (i > 0)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: blank(),
                          ),
                        ),
                      TextSpan(text: part),
                    ],
                  ],
                ),
                style: const TextStyle(
                  fontFamily: kMono,
                  fontSize: 19,
                  height: 1.6,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _recapBody() {
    final s = _step;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title.isEmpty ? AppLocalizations.of(context).lessonToolkitSoFar : s.title,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                    if (s.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        s.subtitle,
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const VoltMascot(size: 76, emotion: VoltEmotion.thinking),
            ],
          ),
          if ((s.formula ?? '').isNotEmpty) ...[
            const SizedBox(height: 14),
            LessonCard(
              bordered: false,
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
              child: Center(
                child: Text(
                  s.formula!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: kMono,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ),
          ],
          for (final item in s.items) ...[
            const SizedBox(height: 14),
            LessonCard(
              bordered: false,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: LessonColors.raised,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.bolt_rounded,
                      color: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.body,
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (item.action != null)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.accent,
                        side: const BorderSide(
                          color: AppColors.accent,
                          width: 1.5,
                        ),
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _openLessonCircuit,
                      child: Text(
                        item.action!,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (s.upNext.isNotEmpty) ...[
            const SizedBox(height: 14),
            LessonCard(
              bordered: false,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.arrow_circle_right_outlined,
                    color: AppColors.textMuted,
                    size: 28,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppLocalizations.of(context).lessonUpNext,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          s.upNext,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _openLessonCircuit() {
    final circuit = widget.lesson.firstCircuit;
    if (circuit == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltSimScreen(
          initialCircuit: circuit,
          lessonTitle: widget.lesson.title,
          autoRun: true,
        ),
      ),
    );
  }

  // ---- bottom area -------------------------------------------------

  Widget _bottom() {
    final s = _step;

    if (_reviewing) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: LessonButton(label: AppLocalizations.of(context).lessonContinue, onPressed: _continue),
      );
    }

    if (_phase != _Phase.answering) return _feedbackSheet();

    if (!s.type.isQuestion) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: LessonButton(label: AppLocalizations.of(context).lessonContinue, onPressed: _continue),
      );
    }

    if (s.type == StepType.fillBlank) {
      return Container(
        color: LessonColors.deep,
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 12,
              children: [
                for (final t in s.tokens)
                  GestureDetector(
                    onTap: () => setState(() => _placed = t),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 58),
                      height: 50,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: LessonColors.card,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _placed == t
                              ? AppColors.accent
                              : LessonColors.chipLine,
                          width: 2,
                        ),
                      ),
                      child: Text(
                        t,
                        style: const TextStyle(
                          fontFamily: kMono,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 26),
            Row(
              children: [
                IconButton(
                  tooltip: AppLocalizations.of(context).lessonResetAnswer,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: () => setState(() => _placed = null),
                ),
                IconButton(
                  tooltip: AppLocalizations.of(context).lessonDeleteLast,
                  icon: const Icon(
                    Icons.backspace_outlined,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: () => setState(() => _placed = null),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: LessonButton(
                    label: AppLocalizations.of(context).lessonCheck,
                    onPressed: _canCheck ? _check : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: LessonButton(
        label: AppLocalizations.of(context).lessonCheck,
        onPressed: _canCheck ? _check : null,
      ),
    );
  }

  Widget _feedbackSheet() {
    final s = _step;
    final ok = _phase == _Phase.correct;
    final l10n = AppLocalizations.of(context);
    final praise = [
      l10n.lessonPraise1,
      l10n.lessonPraise2,
      l10n.lessonPraise3,
      l10n.lessonPraise4,
    ];
    final hasWhy = s.explanation.trim().isNotEmpty;

    String correctAnswerText() {
      switch (s.type) {
        case StepType.multipleChoice:
          return s.correct.isNotEmpty && s.correct.first < s.options.length
              ? s.options[s.correct.first]
              : '';
        case StepType.multiSelect:
          return [
            for (final i in s.correct)
              if (i >= 0 && i < s.options.length) s.options[i],
          ].join(', ');
        case StepType.fillBlank:
          return s.answer;
        case StepType.circuitTask:
          final r = _taskResult;
          if (r == null) return '';
          if (r.problem != null) return r.problem!;
          return [
            for (final o in r.outcomes)
              if (!o.passed) o.check.describe(),
          ].join('; ');
        default:
          return '';
      }
    }

    final mascot = VoltMascot(
      size: 56,
      emotion: ok
          ? (_streak >= 3 ? VoltEmotion.excited : VoltEmotion.happy)
          : VoltEmotion.sad,
    );

    return Container(
      width: double.infinity,
      color: LessonColors.deep,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (ok && _streak >= 3) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 3; i++)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 9),
                    child: Icon(
                      Icons.local_fire_department_rounded,
                      size: 34,
                      color: LessonColors.streak,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '$_streak in a row!',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w800,
                color: AppColors.textSecondary,
              ),
            ),
          ] else if (ok)
            Text(
              praise[_idx % praise.length],
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w800,
                color: AppColors.textSecondary,
              ),
            )
          else ...[
            Row(
              children: [
                const Icon(Icons.cancel_rounded, color: LessonColors.wrong, size: 28),
                const SizedBox(width: 10),
                Text(
                  l10n.lessonNotQuite,
                  style: const TextStyle(
                    color: LessonColors.wrong,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text.rich(
              TextSpan(
                text: s.type == StepType.circuitTask
                    ? l10n.lessonNotMet
                    : l10n.lessonCorrectAnswer,
                children: [
                  TextSpan(
                    text: correctAnswerText(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (hasWhy) TextSpan(text: '. ${s.explanation}'),
                ],
              ),
              style: const TextStyle(
                fontSize: 15,
                height: 1.5,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              mascot,
              const SizedBox(width: 10),
              Expanded(
                child: hasWhy
                    ? GestureDetector(
                        onTap: _showExplanation,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: LessonColors.card,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text.rich(
                            TextSpan(
                              text: l10n.lessonNotSureWhy,
                              children: [
                                TextSpan(
                                  text: l10n.lessonCheckWhy,
                                  style: const TextStyle(
                                    color: LessonColors.ai,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            style: TextStyle(
                              fontSize: 15,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LessonButton(
            label: AppLocalizations.of(context).lessonContinue,
            color: ok ? AppColors.accent : LessonColors.wrong,
            textColor: ok
                ? const Color(0xFF04201A)
                : const Color(0xFF3B0A12),
            onPressed: _continue,
          ),
        ],
      ),
    );
  }
}


/// Live assessment score at the top of the player: marks so far out of 100,
/// green once past the pass mark.
class _ScoreChip extends StatelessWidget {
  const _ScoreChip({required this.score, required this.passMark});

  final double score;
  final int passMark;

  @override
  Widget build(BuildContext context) {
    final points = score.round();
    final passing = points >= passMark;
    final color = passing ? AppColors.accent : AppColors.blue;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            passing ? Icons.emoji_events_rounded : Icons.flag_rounded,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 6),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: Text(
              '$points',
              key: ValueKey(points),
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w900,
                fontSize: 18,
              ),
            ),
          ),
          Text(
            ' / 100',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'PASS $passMark',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w800,
              fontSize: 10.5,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

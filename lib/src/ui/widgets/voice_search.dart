import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// YouTube's voice search: "Listening...", the words as they are heard, a
/// pulsing red microphone, and "Didn't hear that. Try again." when nothing
/// came through. Returns what was said, or null.
Future<String?> showVoiceSearch(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _VoiceSheet(),
  );
}

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet();

  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

enum _Phase { starting, listening, failed, unavailable }

class _VoiceSheetState extends State<_VoiceSheet>
    with SingleTickerProviderStateMixin {
  static final _speech = SpeechToText();
  static bool _ready = false;

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  _Phase _phase = _Phase.starting;
  String _heard = '';
  double _level = 0;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.starting;
      _heard = '';
    });
    try {
      if (!_ready) {
        _ready = await _speech.initialize(onError: _onError, onStatus: _onStatus);
      }
    } catch (e) {
      debugPrint('AI BIT voice: initialise failed — $e');
      _ready = false;
    }
    if (!mounted) return;
    if (!_ready) {
      setState(() => _phase = _Phase.unavailable);
      return;
    }
    setState(() => _phase = _Phase.listening);
    unawaited(_pulse.repeat(reverse: true));
    await _speech.listen(
      onResult: _onResult,
      onSoundLevelChange: (level) {
        if (mounted) setState(() => _level = level);
      },
      listenOptions: SpeechListenOptions(
        listenFor: const Duration(seconds: 15),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.search,
      ),
    );
  }

  void _onResult(SpeechRecognitionResult result) {
    if (!mounted || _done) return;
    setState(() => _heard = result.recognizedWords);
    if (result.finalResult) {
      final words = result.recognizedWords.trim();
      if (words.isEmpty) {
        _fail();
      } else {
        _done = true;
        Navigator.pop(context, words);
      }
    }
  }

  void _onError(SpeechRecognitionError error) {
    debugPrint('AI BIT voice: ${error.errorMsg}');
    _fail();
  }

  void _onStatus(String status) {
    // "done" with nothing heard is YouTube's "Didn't hear that".
    if (status == SpeechToText.doneStatus && _heard.trim().isEmpty) _fail();
  }

  void _fail() {
    if (!mounted || _done) return;
    _pulse.stop();
    setState(() => _phase = _Phase.failed);
  }

  @override
  void dispose() {
    _pulse.dispose();
    if (_speech.isListening) unawaited(_speech.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listening = _phase == _Phase.listening;
    final text = switch (_phase) {
      _Phase.starting => '',
      _Phase.listening => _heard.isEmpty ? 'Listening...' : _heard,
      _Phase.failed => "Didn't hear that. Try again.",
      _Phase.unavailable =>
        'Voice search is not available on this device. '
            'Speech recognition may be turned off.',
    };
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.55,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Text(
              text,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: _heard.isEmpty || !listening
                    ? theme.colorScheme.onSurface.withValues(alpha: 0.7)
                    : theme.colorScheme.onSurface,
              ),
            ),
          ),
          const Spacer(),
          Center(
            child: GestureDetector(
              onTap: listening
                  ? () => unawaited(_speech.stop())
                  : _phase == _Phase.unavailable
                  ? null
                  : _start,
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, child) {
                  // The ring grows with the pulse and with how loud it is.
                  final ring = listening
                      ? 12 + 10 * _pulse.value + (_level.clamp(0, 10) * 2)
                      : 0.0;
                  return Container(
                    width: 72 + ring * 2,
                    height: 72 + ring * 2,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: listening
                          ? const Color(0xFFFF0000).withValues(alpha: 0.18)
                          : Colors.transparent,
                    ),
                    child: child,
                  );
                },
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: listening
                        ? const Color(0xFFFF0000)
                        : theme.colorScheme.surfaceContainerHighest,
                  ),
                  child: Icon(
                    Icons.mic,
                    size: 34,
                    color: listening ? Colors.white : theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            listening ? '' : (_phase == _Phase.failed ? 'Tap the microphone to try again' : ''),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}

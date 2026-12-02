import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../domain/models.dart';
import '../presentation/controllers.dart';
import 'core/widgets.dart';
import 'integrations/rtc_video_surface.dart';

// This layer only owns presentation. The application coordinator continues to
// own the live, signaling, microphone and RTC engine when the call page pops.
class CallMiniWindowLayer extends ConsumerWidget {
  const CallMiniWindowLayer({super.key, required this.router});
  final GoRouter router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final display = ref.watch(
      callProvider.select((value) {
        final call = value.value;
        return (call?.phase, call?.callId, call?.character, call?.video);
      }),
    );
    final phase = display.$1;
    if (phase == null ||
        !{
          CallPhase.creating,
          CallPhase.initializing,
          CallPhase.joining,
          CallPhase.connected,
        }.contains(phase)) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: router.routerDelegate,
      builder: (context, _) {
        if (router.state.uri.path == '/call') return const SizedBox.shrink();
        return _PositionedMiniWindow(
          key: ValueKey(display.$2),
          child: _MiniCallCard(
            phase: phase,
            character: display.$3,
            video: display.$4,
            restore: () {
              // Guard rapid taps: never stack duplicate call routes.
              if (router.state.uri.path != '/call') {
                unawaited(router.push('/call'));
              }
            },
            end: () => ref.read(controllerProvider).calls.end(),
          ),
        );
      },
    );
  }
}

class _PositionedMiniWindow extends StatefulWidget {
  const _PositionedMiniWindow({super.key, required this.child});
  final Widget child;
  @override
  State<_PositionedMiniWindow> createState() => _PositionedMiniWindowState();
}

class _PositionedMiniWindowState extends State<_PositionedMiniWindow> {
  Offset? _position;
  bool _right = true, _dragging = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final media = MediaQuery.of(context);
      const margin = 12.0;
      final left = media.viewPadding.left + margin;
      final top = media.viewPadding.top + margin;
      final right = math.max(
        left,
        box.maxWidth - media.viewPadding.right - margin,
      );
      final bottom = math.max(
        top,
        box.maxHeight -
            math.max(media.viewPadding.bottom, media.viewInsets.bottom) -
            margin,
      );
      final width = math.min(144.0, math.max(0.0, right - left));
      final height = math.min(228.0, math.max(0.0, bottom - top));
      final maxX = right - width, maxY = bottom - height;
      // Clamp on every layout, including keyboard and window-size changes.
      final position = Offset(
        !_dragging
            ? (_right ? maxX : left)
            : (_position?.dx ?? maxX).clamp(left, maxX),
        (_position?.dy ?? top + 72).clamp(top, maxY),
      );
      if (width == 0 || height == 0) return const SizedBox.shrink();
      return Stack(
        children: [
          Positioned(
            left: position.dx,
            top: position.dy,
            width: width,
            height: height,
            child: GestureDetector(
              key: const Key('call-mini-window'),
              onPanStart: (_) => setState(() {
                _dragging = true;
                _position = position;
              }),
              onPanUpdate: (details) => setState(() {
                final current = _position ?? position;
                _position = Offset(
                  (current.dx.clamp(left, maxX) + details.delta.dx).clamp(
                    left,
                    maxX,
                  ),
                  (current.dy.clamp(top, maxY) + details.delta.dy).clamp(
                    top,
                    maxY,
                  ),
                );
              }),
              onPanEnd: (_) => setState(() {
                _dragging = false;
                final current = _position ?? position;
                _right = current.dx + width / 2 >= (left + right) / 2;
                _position = Offset(
                  _right ? maxX : left,
                  current.dy.clamp(top, maxY),
                );
              }),
              onPanCancel: () => setState(() {
                _dragging = false;
                _position = Offset(_right ? maxX : left, position.dy);
              }),
              child: RepaintBoundary(child: widget.child),
            ),
          ),
        ],
      );
    },
  );
}

class _MiniCallCard extends ConsumerWidget {
  const _MiniCallCard({
    required this.phase,
    required this.character,
    required this.video,
    required this.restore,
    required this.end,
  });
  final CallPhase phase;
  final Character? character;
  final RemoteVideo? video;
  final VoidCallback restore;
  final Future<void> Function() end;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      LayoutBuilder(builder: (context, box) => _card(context, ref, box));

  Widget _card(BuildContext context, WidgetRef ref, BoxConstraints box) {
    final scaler = MediaQuery.textScalerOf(context);
    final footerHeight = math.min(
      box.maxHeight,
      math.max(64.0, (scaler.scale(12) + scaler.scale(11)) * 1.5 + 16),
    );
    return Material(
      elevation: 12,
      color: const Color(0xFF17191F),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: Color(0x26FFFFFF)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SizedBox.expand(
            key: const Key('call-mini-media'),
            child: video != null
                ? RtcVideoSurface(
                    key: ValueKey('${video!.roomId}:${video!.uid}'),
                    session: ref.read(controllerProvider).calls.rtc,
                    video: video!,
                  )
                : character != null
                ? Portrait(character!, height: double.infinity)
                : const SizedBox.shrink(),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: math.min(box.maxHeight, footerHeight + 28),
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x0017191F), Color(0xB317191F)],
                  ),
                ),
              ),
            ),
          ),
          // An opaque hit target keeps native video from consuming gestures.
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('call-mini-restore'),
              onTap: restore,
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.open_in_full,
                    size: 18,
                    color: Colors.white,
                    semanticLabel: context.s.returnToCall,
                    shadows: const [Shadow(blurRadius: 4)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: footerHeight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                key: const Key('call-mini-footer'),
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: restore,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              character?.name ?? context.s.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                shadows: [Shadow(blurRadius: 4)],
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              context.s.status(phase.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF99DDC5),
                                shadows: [Shadow(blurRadius: 4)],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AppIconButton(
                    key: const Key('call-mini-end'),
                    label: context.s.endCall,
                    destructive: true,
                    lite: true,
                    onPressed: () => unawaited(guarded(context, end)),
                    icon: Icon(
                      Icons.call_end,
                      size: 22,
                      semanticLabel: context.s.endCall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

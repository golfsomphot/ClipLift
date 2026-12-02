import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../../app/theme.dart';
import '../../data/video_engine_repository.dart';

/// CapCut-style timeline: a strip of frame thumbnails scrolling under a fixed
/// white playhead in the centre. Dragging the strip scrubs the video.
class TimelineStrip extends StatefulWidget {
  const TimelineStrip({
    super.key,
    required this.frames,
    required this.durationMs,
    required this.positionMs,
    required this.onScrub,
    required this.onScrubEnd,
    this.tileWidth = 56,
    this.height = 64,
  });

  final List<PreviewFrame?> frames;
  final int durationMs;
  final int positionMs;
  final ValueChanged<int> onScrub;
  final ValueChanged<int> onScrubEnd;
  final double tileWidth;
  final double height;

  @override
  State<TimelineStrip> createState() => _TimelineStripState();
}

class _TimelineStripState extends State<TimelineStrip> {
  final _scroll = ScrollController();
  bool _userDragging = false;

  double get _stripWidth => widget.frames.length * widget.tileWidth;

  int _positionFor(double offset) {
    if (_stripWidth <= 0 || widget.durationMs <= 0) return 0;
    return (offset.clamp(0, _stripWidth) / _stripWidth * widget.durationMs).round();
  }

  double _offsetFor(int positionMs) => widget.durationMs <= 0 ? 0 : positionMs / widget.durationMs * _stripWidth;

  @override
  void didUpdateWidget(TimelineStrip old) {
    super.didUpdateWidget(old);
    if (!_userDragging && _scroll.hasClients) {
      final target = _offsetFor(widget.positionMs).clamp(0.0, _scroll.position.maxScrollExtent);
      if ((target - _scroll.offset).abs() > 0.5) _scroll.jumpTo(target);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onNotification(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _userDragging = true;
    } else if (n is ScrollUpdateNotification && _userDragging) {
      widget.onScrub(_positionFor(n.metrics.pixels));
    } else if (n is UserScrollNotification && n.direction == ScrollDirection.idle && _userDragging) {
      _userDragging = false;
      widget.onScrubEnd(_positionFor(n.metrics.pixels));
    } else if (n is ScrollEndNotification && _userDragging) {
      _userDragging = false;
      widget.onScrubEnd(_positionFor(n.metrics.pixels));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final half = constraints.maxWidth / 2;
      return SizedBox(
        height: widget.height + 16,
        child: Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onNotification,
              child: SingleChildScrollView(
                key: const Key('timelineScroll'),
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                padding: EdgeInsets.symmetric(horizontal: half, vertical: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    children: [
                      for (final f in widget.frames)
                        SizedBox(
                          width: widget.tileWidth,
                          height: widget.height,
                          child: f == null
                              ? const DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceRaised,
                                    border: Border(right: BorderSide(color: AppColors.bg, width: 0.5)),
                                  ),
                                )
                              : Image.file(File(f.path), fit: BoxFit.cover, gaplessPlayback: true),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // Fixed playhead.
            Positioned(
              left: half - 1,
              top: 0,
              bottom: 0,
              child: const IgnorePointer(
                child: SizedBox(width: 2, child: ColoredBox(color: Colors.white)),
              ),
            ),
          ],
        ),
      );
    });
  }
}

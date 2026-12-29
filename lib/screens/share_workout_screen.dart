import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../services/api_service.dart';
import '../services/pro_service.dart';
import '../services/units.dart';
import '../services/workout_outbox.dart';
import '../widgets/pro_lock.dart';
import '../widgets/workout_share_card.dart';
import 'create_post_screen.dart';

/// Turns a workout into an image: to send to another app, to keep in the
/// phone's photos, or to leave as it is and post on Fitrybe.
///
/// Pops with true once it has been posted on Fitrybe.
class ShareWorkoutScreen extends StatefulWidget {
  const ShareWorkoutScreen({
    super.key,
    required this.workout,
    this.pendingId,
    this.isPosted = false,
  });

  final Map<String, dynamic> workout;

  /// Set while the workout is still only on this phone. An image needs no
  /// server, but a post on Fitrybe waits for the upload.
  final String? pendingId;

  /// It is on the feed already.
  final bool isPosted;

  @override
  State<ShareWorkoutScreen> createState() => _ShareWorkoutScreenState();
}

class _ShareWorkoutScreenState extends State<ShareWorkoutScreen> {
  static const Color _accent = Color(0xFFFF5722);

  final PageController _pages = PageController(viewportFraction: 0.82);
  final GlobalKey _shareButton = GlobalKey();
  final Map<ShareDesign, GlobalKey> _cards = {
    for (final d in ShareDesign.values) d: GlobalKey(),
  };

  late Map<String, dynamic> _workout = widget.workout;
  bool _isLoadingRoute = false;
  int _page = 0;
  ShareFormat _format = ShareFormat.story;
  ShareBackdrop _backdrop = ShareBackdrop.black;
  MemoryImage? _photo;

  /// Which button is at work: only one image is made at a time.
  String? _busy;

  String? get _id => _workout['id'] as String?;

  List<ShareDesign> _designsFor(ShareWorkout workout) => [
        for (final d in ShareDesign.values)
          if (d != ShareDesign.route || workout.hasRoute) d,
      ];

  bool _isLocked(ShareDesign design) => design.isPro && ProService().isLocked;

  @override
  void initState() {
    super.initState();
    WorkoutOutbox().addListener(_onOutbox);
    _onOutbox();
    _loadRoute();
  }

  @override
  void dispose() {
    WorkoutOutbox().removeListener(_onOutbox);
    _pages.dispose();
    super.dispose();
  }

  /// It may finish uploading while an image is being chosen.
  void _onOutbox() {
    final pendingId = widget.pendingId;
    if (pendingId == null || _id != null) return;
    final saved = WorkoutOutbox().uploaded(pendingId);
    if (saved == null || !mounted) return;
    setState(() => _workout = {
          ..._workout,
          for (final e in saved.entries)
            if (e.value != null) e.key: e.value,
        });
  }

  /// Lists leave routes out, being thousands of points each.
  Future<void> _loadRoute() async {
    final id = _id;
    if (id == null ||
        _workout['routeData'] != null ||
        ((_workout['distance'] as num?) ?? 0) <= 0) {
      return;
    }
    _isLoadingRoute = true;
    final full = await ApiService.getActivity(id);
    if (!mounted) return;
    setState(() {
      _isLoadingRoute = false;
      if (full != null) _workout = {..._workout, ...full};
    });
    if (full == null) _say("Couldn't load the route. Check your connection.");
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  Future<void> _pickPhoto() async {
    HapticFeedback.lightImpact();
    // Back to the photo already chosen. Tapping it again changes it.
    if (_photo != null && _backdrop != ShareBackdrop.photo) {
      setState(() => _backdrop = ShareBackdrop.photo);
      return;
    }
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFF1B1B1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        Widget option(IconData icon, String label, ImageSource source) =>
            ListTile(
              leading: Icon(icon, color: Colors.white70),
              title: Text(
                label,
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.white, fontWeight: FontWeight.w600),
              ),
              onTap: () => Navigator.pop(ctx, source),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                option(Icons.photo_library_outlined, 'Choose a photo',
                    ImageSource.gallery),
                option(Icons.photo_camera_outlined, 'Take a photo',
                    ImageSource.camera),
              ],
            ),
          ),
        );
      },
    );
    if (source == null || !mounted) return;
    try {
      final file = await ImagePicker()
          .pickImage(source: source, maxWidth: 2160, maxHeight: 2880);
      if (file == null) return;
      final photo = MemoryImage(await file.readAsBytes());
      if (!mounted) return;
      // Decoded first, so it can never be shared half drawn.
      Object? broken;
      await precacheImage(photo, context, onError: (e, _) => broken = e);
      if (broken != null) throw broken!;
      if (!mounted) return;
      setState(() {
        _photo = photo;
        _backdrop = ShareBackdrop.photo;
      });
    } catch (e) {
      debugPrint('Share photo error: $e');
      _say("Couldn't open that photo. Check that Fitrybe may use your "
          '${source == ImageSource.camera ? 'camera' : 'photos'}.');
    }
  }

  /// The image on screen, at full size.
  Future<Uint8List> _render() async {
    final designs = _designsFor(ShareWorkout.from(_workout));
    final design = designs[_page.clamp(0, designs.length - 1)];
    final card = _cards[design]!.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await card.toImage(pixelRatio: ShareFormat.pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _run(String button, Future<void> Function() action) async {
    if (_busy != null) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = button);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _share() => _run('share', () async {
        // An iPad opens the list of apps out of the button that was pressed.
        final button =
            _shareButton.currentContext?.findRenderObject() as RenderBox?;
        final origin = button == null
            ? null
            : button.localToGlobal(Offset.zero) & button.size;
        try {
          await SharePlus.instance.share(ShareParams(
            files: [XFile.fromData(await _render(), mimeType: 'image/png')],
            fileNameOverrides: const ['fitrybe-workout.png'],
            sharePositionOrigin: origin,
          ));
        } catch (e) {
          debugPrint('Share workout error: $e');
          _say("Couldn't share the image. Try saving it instead.");
        }
      });

  Future<void> _save() => _run('save', () async {
        try {
          await Gal.putImageBytes(await _render(), name: 'fitrybe-workout');
          _say('Saved to your photos');
        } on GalException catch (e) {
          debugPrint('Save workout image error: $e');
          _say(switch (e.type) {
            GalExceptionType.permissionDenied =>
              'Allow Fitrybe to add photos in your phone settings, then try again.',
            GalExceptionType.notEnoughSpace =>
              'Your phone is out of space for photos.',
            _ => "Couldn't save the image. Try again.",
          });
        } catch (e) {
          debugPrint('Save workout image error: $e');
          _say("Couldn't save the image. Try again.");
        }
      });

  Future<void> _post() async {
    HapticFeedback.mediumImpact();
    final posted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CreatePostScreen(activity: _workout)),
    );
    if (posted == true && mounted) Navigator.pop(context, true);
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        backgroundColor: const Color(0xFF1F1F22),
        content: Text(
          message,
          style: GoogleFonts.hankenGrotesk(color: Colors.white),
        ),
      ));
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          'Share',
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          for (final f in ShareFormat.values)
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() => _format = f);
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 44),
              ),
              child: Text(
                f.label,
                style: GoogleFonts.hankenGrotesk(
                  color: f == _format ? Colors.white : Colors.white38,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([Units.notifier, ProService()]),
          builder: (context, _) {
            final workout = ShareWorkout.from(_workout);
            final designs = _designsFor(workout);
            return Column(
              children: [
                const SizedBox(height: 8),
                Expanded(
                  child: _isLoadingRoute
                      ? const Center(
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white38),
                        )
                      : PageView(
                          controller: _pages,
                          onPageChanged: (i) => setState(() => _page = i),
                          children: [
                            for (final d in designs) _preview(workout, d),
                          ],
                        ),
                ),
                const SizedBox(height: 14),
                _buildDots(designs.length),
                const SizedBox(height: 16),
                _buildBackdrops(),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: _buildActions(
                      designs[_page.clamp(0, designs.length - 1)]),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _preview(ShareWorkout workout, ShareDesign design) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: AspectRatio(
          aspectRatio: _format.size.aspectRatio,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Outside the image itself, which has nothing there.
                if (_backdrop == ShareBackdrop.none)
                  const CustomPaint(painter: _Checks(12)),
                FittedBox(
                  child: RepaintBoundary(
                    key: _cards[design],
                    child: WorkoutShareCard(
                      workout: workout,
                      design: design,
                      format: _format,
                      backdrop: _backdrop,
                      photo: _photo,
                    ),
                  ),
                ),
                // Black on a black screen needs an edge to be seen by.
                if (_backdrop == ShareBackdrop.black)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white12),
                    ),
                  ),
                if (_isLocked(design))
                  const Positioned(top: 12, right: 12, child: ProTag()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDots(int count) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == _page ? 18 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: i == _page ? _accent : Colors.white24,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      );

  Widget _buildBackdrops() => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final b in ShareBackdrop.values)
            Tooltip(
              message: b.label,
              excludeFromSemantics: true,
              child: Semantics(
                button: true,
                selected: b == _backdrop,
                label: b.label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: b == ShareBackdrop.photo
                      ? _pickPhoto
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _backdrop = b);
                        },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Container(
                      width: 42,
                      height: 42,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color:
                              b == _backdrop ? Colors.white : Colors.white24,
                          width: b == _backdrop ? 2 : 1,
                        ),
                      ),
                      child: ClipOval(child: _swatch(b)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _swatch(ShareBackdrop backdrop) => switch (backdrop) {
        ShareBackdrop.photo => _photo == null
            ? const Icon(Icons.add_photo_alternate_outlined,
                color: Colors.white, size: 20)
            : Image(
                image: ResizeImage(_photo!, width: 120),
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
        ShareBackdrop.black => const ColoredBox(color: Color(0xFF111113)),
        ShareBackdrop.orange => const ColoredBox(color: WorkoutShareCard.orange),
        ShareBackdrop.none => const CustomPaint(painter: _Checks(6)),
      };

  Widget _buildActions(ShareDesign design) {
    final ready = !_isLoadingRoute && _busy == null;
    final isLocked = _isLocked(design);
    return Row(
      children: [
        if (!isLocked) ...[
          Expanded(
            child: _button(
              'Save',
              onPressed: ready ? _save : null,
              isBusy: _busy == 'save',
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: _button(
            widget.isPosted ? 'Posted' : 'Post',
            onPressed:
                ready && _id != null && !widget.isPosted ? _post : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: isLocked
              ? _button(
                  'Unlock with Pro',
                  icon: Icons.lock_open_rounded,
                  onPressed: () => openPro(context),
                )
              : _button(
                  'Share',
                  key: _shareButton,
                  icon: Icons.ios_share_rounded,
                  onPressed: ready ? _share : null,
                  isBusy: _busy == 'share',
                ),
        ),
      ],
    );
  }

  /// Filled with [icon], for the main one, and outlined without.
  Widget _button(
    String label, {
    Key? key,
    IconData? icon,
    required VoidCallback? onPressed,
    bool isBusy = false,
  }) {
    final isMain = icon != null;
    return SizedBox(
      key: key,
      height: 50,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: isMain ? _accent : null,
          disabledBackgroundColor:
              isMain ? _accent.withValues(alpha: 0.3) : null,
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: StadiumBorder(
            side: isMain
                ? BorderSide.none
                : const BorderSide(color: Colors.white24),
          ),
        ),
        child: isBusy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 18),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      label,
                      style: GoogleFonts.hankenGrotesk(
                          fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// The grey squares that stand for nothing being there.
class _Checks extends CustomPainter {
  const _Checks(this.side);

  final double side;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF3A3A3F));
    final light = Paint()..color = const Color(0xFF4C4C52);
    for (var y = 0; y * side < size.height; y++) {
      for (var x = y % 2; x * side < size.width; x += 2) {
        canvas.drawRect(
            Rect.fromLTWH(x * side, y * side, side, side), light);
      }
    }
  }

  @override
  bool shouldRepaint(_Checks old) => old.side != side;
}

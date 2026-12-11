import 'dart:ui';

/// Shared oblique projection geometry for both:
/// - 3D Archival Bookshelf (Novel / Manga): portrait paperback books
/// - 3D Square CD / Blu-ray Case Rack (Video / Anime): strict 1:1 square crystal jewel cases
///   with an optical disc spinning in place inside the case window.
abstract final class ArchiveShelfGeometry {
  static const maxViewportWidth = 520.0;
  static const depthX = 0.66;
  static const depthY = -0.30;
  static const rowStep = 2.5;

  // ---------- Book Shelf Proportions (Novel / Manga) ----------
  static double spineFor(double width) => (width * 0.043).clamp(15.0, 19.0);
  static double pitchFor(double width) => spineFor(width) + 11.5;
  static double coverFor(double width) => (width * 0.32).clamp(100.0, 128.0);
  static double bodyHeight(double cover) => (cover - 20) * 166 / 118 + 54;
  static double footprint(double spine, double cover) => spine + cover * depthX;
  static double pullDistance(double cover) => cover * 0.84;

  static double baseY(double cover, double height) =>
      -cover * depthY + height * 0.52 + 12;

  static double rowHeight(double cover, double height) =>
      baseY(cover, height) + height + 54;

  static double railY(double distance) {
    final d = distance.clamp(-7.0, 7.0);
    return d * rowStep + d * d * 0.45;
  }

  /// Continuous oblique pull-out + smoothstep vertical lift for a focused book.
  static Offset origin(double cover, double height, double weight) {
    final pull = pullDistance(cover) * weight * (1.24 - 0.24 * weight);
    final lift = weight * weight * (3 - 2 * weight);
    return Offset(
      -pull * depthX,
      baseY(cover, height) - pull * depthY - height * 0.52 * lift,
    );
  }

  // ---------- Square CD / Blu-ray Jewel Case Rack (Video / Anime) ----------
  /// Slimmer crystal jewel-case spine compared to a paperback book.
  static double discSpineFor(double width) => (width * 0.032).clamp(11.5, 14.5);

  /// Parallel oblique rack spacing matching Wenku8's rhythmic spine row.
  static double discPitchFor(double width) => discSpineFor(width) + 11.5;

  /// Strict 1:1 square CD / Blu-ray jewel-case face dimension.
  static double discCaseSizeFor(double width) =>
      (width * 0.39).clamp(132.0, 160.0);

  static double discPullDistance(double caseSize) => caseSize * 0.80;

  static double discBaseY(double caseSize) =>
      -caseSize * depthY + caseSize * 0.44 + 22;

  static double discRowHeight(double caseSize) =>
      discBaseY(caseSize) + caseSize + 52;

  /// Oblique pull-out + smoothstep vertical lift along the exact same rail wave as books.
  static Offset discCaseOrigin(double caseSize, double weight) {
    final pull = discPullDistance(caseSize) * weight * (1.22 - 0.22 * weight);
    final lift = weight * weight * (3 - 2 * weight);
    return Offset(
      -pull * depthX,
      discBaseY(caseSize) - pull * depthY - caseSize * 0.44 * lift,
    );
  }
}

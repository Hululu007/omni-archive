import 'package:flutter_test/flutter_test.dart';
import 'package:omni_archive/widgets/archive_scroll_simulation.dart';
import 'package:omni_archive/widgets/archive_shelf_geometry.dart';

void main() {
  group('ArchiveShelfGeometry', () {
    test('book pull-out lifts focused volume monotonically', () {
      const cover = 116.0;
      const height = 190.0;
      final rest = ArchiveShelfGeometry.origin(cover, height, 0.0);
      final focus = ArchiveShelfGeometry.origin(cover, height, 1.0);
      // Focused book pulls left along -depthX and lifts up (smaller y)
      expect(focus.dx, lessThan(rest.dx));
      expect(focus.dy, lessThan(rest.dy));
    });

    test('square CD jewel case pulls forward and lifts cleanly in oblique rail', () {
      const caseSize = 144.0;
      final rest = ArchiveShelfGeometry.discCaseOrigin(caseSize, 0.0);
      final focus = ArchiveShelfGeometry.discCaseOrigin(caseSize, 1.0);
      expect(focus.dx, lessThan(rest.dx));
      expect(focus.dy, lessThan(rest.dy));
    });
  });

  group('ArchiveScrollSimulation', () {
    test('snaps precisely to an integer multiple of pitch', () {
      const pitch = 28.0;
      final sim = ArchiveScrollSimulation(
        position: 40.0,
        velocity: 420.0,
        pitch: pitch,
      );
      expect(sim.target % pitch, closeTo(0.0, 0.001));
      expect(sim.x(10.0), closeTo(sim.target, 0.01));
      expect(sim.isDone(10.0), isTrue);
    });
  });
}

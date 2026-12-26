/// Multi-tier packaging conversions for sachets / strips / jars:
/// `CV (Case) -> Outer / Jar / Patti -> Pcs (UT)`.
class PackHierarchyHelper {
  const PackHierarchyHelper._();

  /// Resolves how many pieces (UT) make 1 Outer. When both [pcsPerPatti] and
  /// [pattiPerOuter] are set (`> 0`), computes `pcsPerPatti * pattiPerOuter`.
  /// Otherwise uses direct [pcsPerOuter] if provided.
  static int effectivePcsPerOuter({
    required int pcsPerPatti,
    required int pattiPerOuter,
    int pcsPerOuter = 0,
  }) {
    if (pcsPerPatti > 0 && pattiPerOuter > 0) {
      return pcsPerPatti * pattiPerOuter;
    }
    return pcsPerOuter > 0 ? pcsPerOuter : 0;
  }

  static int totalUnitsFromTiers({
    int cases = 0,
    int outers = 0,
    int jars = 0,
    int pattis = 0,
    int units = 0,
    required int unitsPerCase,
    int pcsPerPatti = 0,
    int pattiPerOuter = 0,
    int pcsPerOuter = 0,
    int pcsPerJar = 0,
  }) {
    final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
    final effOuter = effectivePcsPerOuter(
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
    );
    return (cases.clamp(0, 999999) * safeUpc) +
        (effOuter > 0 ? outers.clamp(0, 999999) * effOuter : 0) +
        (pcsPerJar > 0 ? jars.clamp(0, 999999) * pcsPerJar : 0) +
        (pcsPerPatti > 0 ? pattis.clamp(0, 999999) * pcsPerPatti : 0) +
        units.clamp(0, 9999999);
  }

  static ({int cases, int outers, int jars, int pattis, int units})
  decomposeTotalUnits({
    required int totalUnits,
    required int unitsPerCase,
    int? enteredCases,
    int pcsPerPatti = 0,
    int pattiPerOuter = 0,
    int pcsPerOuter = 0,
    int pcsPerJar = 0,
  }) {
    var rem = totalUnits < 0 ? 0 : totalUnits;
    final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
    final cases = enteredCases?.clamp(0, rem ~/ safeUpc) ?? rem ~/ safeUpc;
    rem -= cases * safeUpc;

    final effOuter = effectivePcsPerOuter(
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
    );

    // Decompose remaining units across enabled intermediate tiers from largest to
    // smallest (ties broken Outer -> Jar -> Patti).
    final activeTiers = <({String key, int size, int rank})>[
      if (effOuter > 0) (key: 'outer', size: effOuter, rank: 0),
      if (pcsPerJar > 0) (key: 'jar', size: pcsPerJar, rank: 1),
      if (pcsPerPatti > 0) (key: 'patti', size: pcsPerPatti, rank: 2),
    ]..sort((a, b) {
        final cmp = b.size.compareTo(a.size);
        return cmp != 0 ? cmp : a.rank.compareTo(b.rank);
      });

    int outers = 0;
    int jars = 0;
    int pattis = 0;
    for (final tier in activeTiers) {
      final count = rem ~/ tier.size;
      rem = rem % tier.size;
      switch (tier.key) {
        case 'outer':
          outers = count;
        case 'jar':
          jars = count;
        case 'patti':
          pattis = count;
      }
    }

    return (
      cases: cases,
      outers: outers,
      jars: jars,
      pattis: pattis,
      units: rem,
    );
  }

  static String formatBreakdown({
    required int totalUnits,
    required int unitsPerCase,
    int? enteredCases,
    int pcsPerPatti = 0,
    int pattiPerOuter = 0,
    int pcsPerOuter = 0,
    int pcsPerJar = 0,
  }) {
    if (totalUnits <= 0) return '0 UT';
    final d = decomposeTotalUnits(
      totalUnits: totalUnits,
      unitsPerCase: unitsPerCase,
      enteredCases: enteredCases,
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
      pcsPerJar: pcsPerJar,
    );
    final parts = <String>[
      if (d.cases > 0) '${d.cases} CS',
      if (d.outers > 0) '${d.outers} Ot',
      if (d.jars > 0) '${d.jars} Jr',
      if (d.pattis > 0) '${d.pattis} Pt',
      if (d.units > 0) '${d.units} UT',
    ];
    return parts.isEmpty ? '0 UT' : parts.join(' ');
  }
}

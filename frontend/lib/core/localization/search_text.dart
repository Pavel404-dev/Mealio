/// Fold accents for local search only. Never change stored names or IDs.
String foldSearchText(String value) => value
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAllMapped(
      RegExp('[áäčďéíĺľňóôŕšťúýž]'),
      (m) => 'aacdeillnoorstuyz'['áäčďéíĺľňóôŕšťúýž'.indexOf(m[0]!)],
    );

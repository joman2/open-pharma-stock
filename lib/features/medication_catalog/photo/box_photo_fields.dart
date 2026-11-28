class BoxPhotoFields {
  const BoxPhotoFields({
    this.displayName = '',
    this.strength = '',
    this.pharmaceuticalForm = '',
    this.presentation = '',
    this.activeSubstance = '',
    this.holder = '',
  });
  final String displayName,
      strength,
      pharmaceuticalForm,
      presentation,
      activeSubstance,
      holder;
  factory BoxPhotoFields.fromText(String input) {
    final lines = input
        .split(RegExp(r'\r?\n'))
        .map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
        .where((s) => s.isNotEmpty)
        .toList();
    String labelled(String p) => lines
        .where((l) => RegExp(p, caseSensitive: false).hasMatch(l))
        .map((l) => l.replaceFirst(RegExp(p, caseSensitive: false), '').trim())
        .firstWhere((v) => v.isNotEmpty, orElse: () => '');
    final form = RegExp(
      r'\b(comprimidos?(?:\s+revestidos?)?|cápsulas?|solução|xarope|pomada|creme|gel|gotas?)\b',
      caseSensitive: false,
    );
    final dose = RegExp(
      r'\d+(?:[,.]\d+)?\s*(?:mg|g|µg|mcg|ml|%)(?:\s*/\s*(?:mg|g|µg|mcg|ml|%))?(?:\s*\+\s*\d+(?:[,.]\d+)?\s*(?:mg|g|µg|mcg|ml|%)(?:\s*/\s*(?:mg|g|µg|mcg|ml|%))?)*',
      caseSensitive: false,
    );
    String first(RegExp re) => lines
        .map((l) => re.firstMatch(l)?.group(0) ?? '')
        .firstWhere((v) => v.isNotEmpty, orElse: () => '');
    final name = lines.firstWhere(
      (l) => !RegExp(
        r'^(uso oral|composição|composicao|titular|fabricante|dose|quantidade|substância ativa|substancia ativa)\b|^\d+(?:[,.]\d+)?\s*(?:mg|g|µg|mcg|ml|%)|^(?:\d+\s+)?(?:comprimidos?|cápsulas?|solução|xarope|pomada|creme|gel|gotas?)',
        caseSensitive: false,
      ).hasMatch(l),
      orElse: () => '',
    );
    return BoxPhotoFields(
      displayName: _isPlausibleName(name) ? name : '',
      strength: first(dose),
      pharmaceuticalForm: first(form),
      presentation: first(
        RegExp(
          r'\b\d+\s+(?:comprimidos?(?:\s+revestidos?)?|cápsulas?|ml|unidades?)\b',
          caseSensitive: false,
        ),
      ),
      activeSubstance: labelled(
        r'^(?:substância ativa|substancia ativa)\s*:\s*',
      ),
      holder: labelled(
        r'^(?:titular|titular da autorização|fabricante)\s*:\s*',
      ),
    );
  }
  static bool _isPlausibleName(String value) {
    if (value.length < 3 || value.length > 100) return false;
    // Reject OCR artefacts, without guessing a brand from a medicine list.
    return RegExp(r"^[A-Za-zÀ-ÖØ-öø-ÿ0-9\s'’®™-]+$").hasMatch(value) &&
        RegExp(r'[A-Za-zÀ-ÖØ-öø-ÿ]{3}').hasMatch(value);
  }
}

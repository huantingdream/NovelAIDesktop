enum AppLanguage {
  zh('简体中文'),
  en('English');

  const AppLanguage(this.label);
  final String label;

  static AppLanguage fromString(String? raw) =>
      raw == 'en' ? AppLanguage.en : AppLanguage.zh;
}

class S {
  const S(this.lang);
  final AppLanguage lang;

  bool get zh => lang == AppLanguage.zh;

  String t(String zhText, String enText) => zh ? zhText : enText;
}

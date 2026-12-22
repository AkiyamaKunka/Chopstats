/// The zh templates put an ASCII space next to {provider}: right beside a
/// Latin name ('停止发送给 Google Gemini') but wrong beside a CJK one, the
/// server plans ('停止发送给 你服务器上的 Claude') or a zh name ('豆包 在当前
/// 网络地区不可用'). This drops a single U+0020 whose neighbours on BOTH
/// sides are CJK (Han incl. Ext-A, CJK symbols and punctuation, full-width
/// forms), so it is a no-op for text without such a pair, every locale's.
/// Double spaces, NBSP and newlines are left alone.
String joinCjkSpaces(String text) =>
    text.contains(' ') ? text.replaceAll(_cjkSpaceCjk, '') : text;

const _cjk = r'[　-〿㐀-䶿一-鿿＀-￯]';
final _cjkSpaceCjk = RegExp('(?<=$_cjk) (?=$_cjk)');

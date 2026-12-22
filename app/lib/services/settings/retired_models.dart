/// Models their maker switches off, by exact name, with the first day a
/// request for one fails. [AppSettings.load] (app_settings.dart) puts the
/// provider's default in place of a stored one: without that, a phone that
/// once picked such a model gets no analysis any more.
///
/// A name belongs here only when the maker's own list of retired models has
/// it with a date, and when a user of this app can have stored it: the
/// model picker offered it once, or it reads photos and could be typed.
/// Every other name is the user's own choice and is never replaced.
library;

/// The model every version up to 1.9.0 asked Qwen for when the user had
/// not chosen one.
const String firstQwenDefault = 'qwen3-vl-flash';

const Map<String, String> _goneFrom = {
  // Qwen: help.aliyun.com/zh/model-studio/model-depreciation
  firstQwenDefault: '2026-10-10',
  'qwen3-vl-flash-2025-10-15': '2026-10-10',
  'qwen3-vl-flash-2026-01-22': '2026-10-10',
  'qwen3-vl-plus-2025-09-23': '2026-10-10',
  'qwen3-vl-plus-2025-12-19': '2026-10-10',
  'qwen3-vl-8b-instruct': '2026-10-10',
  'qwen3-vl-8b-thinking': '2026-10-10',
  'qwen3-vl-30b-a3b-instruct': '2026-10-10',
  'qwen3-vl-30b-a3b-thinking': '2026-10-10',
  'qwen3-vl-32b-instruct': '2026-10-10',
  'qwen3-vl-32b-thinking': '2026-10-10',
  'qwen3-vl-235b-a22b-instruct': '2026-10-10',
  'qwen3-vl-235b-a22b-thinking': '2026-10-10',
  'qwen-vl-max': '2026-10-10',
  'qwen-vl-plus': '2026-10-10',
  'qwen-vl-max-latest': '2026-05-13',
  'qwen-vl-max-2025-08-13': '2026-05-13',
  'qwen-vl-max-2025-04-08': '2026-05-13',
  'qwen-vl-max-2025-04-02': '2026-05-13',
  'qwen-vl-max-2025-01-25': '2026-05-13',
  'qwen-vl-max-1230': '2026-05-13',
  'qwen-vl-max-1119': '2026-05-13',
  'qwen-vl-plus-latest': '2026-05-13',
  'qwen-vl-plus-2025-08-15': '2026-05-13',
  'qwen-vl-plus-2025-07-10': '2026-05-13',
  'qwen-vl-plus-2025-05-07': '2026-05-13',
  'qwen-vl-plus-2025-01-25': '2026-05-13',
  'qwen-vl-plus-0102': '2026-05-13',
  'qwen2.5-vl-72b-instruct': '2026-05-13',
  'qwen2.5-vl-32b-instruct': '2026-05-13',
  'qwen2.5-vl-7b-instruct': '2026-05-13',
  'qwen2.5-vl-3b-instruct': '2026-05-13',
  // Announced; it answers until that day.
  'qwen3-vl-plus': '2027-03-01',
  // OpenAI: developers.openai.com/api/docs/deprecations.
  'gpt-5-chat-latest': '2026-07-23',
  'gpt-5.1-chat-latest': '2026-07-23',
  'gpt-5.2-chat-latest': '2026-08-10',
  'gpt-5.3-chat-latest': '2026-08-10',
  'gpt-4-turbo': '2026-10-23',
  'gpt-4-turbo-2024-04-09': '2026-10-23',
  'gpt-4.1-nano': '2026-10-23',
  'gpt-4.1-nano-2025-04-14': '2026-10-23',
  'o1': '2026-10-23',
  'o1-2024-12-17': '2026-10-23',
  'o4-mini': '2026-10-23',
  'o4-mini-2025-04-16': '2026-10-23',
  'gpt-5': '2026-12-11',
  'gpt-5-2025-08-07': '2026-12-11',
  'gpt-5-mini': '2026-12-11',
  'gpt-5-mini-2025-08-07': '2026-12-11',
  'gpt-5-nano': '2026-12-11',
  'gpt-5-nano-2025-08-07': '2026-12-11',
  'o3': '2026-12-11',
  'o3-2025-04-16': '2026-12-11',
  'gpt-4o-2024-05-13': '2026-10-23',
  // Announced; they answer until that day.
  'gpt-4.1': '2027-01-14',
  'gpt-4.1-2025-04-14': '2027-01-14',
  'gpt-4.1-mini': '2027-01-14',
  'gpt-4.1-mini-2025-04-14': '2027-01-14',
  'gpt-4o': '2027-01-14',
  'gpt-4o-2024-08-06': '2027-01-14',
  'gpt-4o-2024-11-20': '2027-01-14',
  'gpt-4o-mini': '2027-01-14',
  'gpt-4o-mini-2024-07-18': '2027-01-14',
};

/// Whether [model]'s maker has switched it off by [now].
bool isRetiredModel(String model, DateTime now) {
  final day = _goneFrom[model];
  return day != null && !now.isBefore(DateTime.parse(day));
}

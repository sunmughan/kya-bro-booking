// Creator categories: the one canonical list used by registration,
// the admin editor and the browse filter. Every entry is a real
// creator niche — nothing invented, and the common niches are all
// here. A creator picks exactly one at registration; the browse
// screen filters on the same values, so the two can never drift.
//
// Legacy free-text categories (typed before this list existed) are
// never rewritten: [canonicalCreatorCategory] returns the canonical
// spelling on a case-insensitive match and keeps any other value
// untouched, so an old profile keeps its category.

/// All creator categories, alphabetical. Pick one at registration.
const List<String> creatorCategories = [
  'Agriculture',
  'Art & Design',
  'Astrology',
  'Automobiles',
  'Baking',
  'Beauty',
  'Business',
  'Career & Jobs',
  'Comedy',
  'Cooking',
  'Dance',
  'Devotional',
  'DIY & Crafts',
  'Education',
  'Entertainment',
  'Esports',
  'Fashion',
  'Finance',
  'Fitness',
  'Food',
  'Gadgets',
  'Gaming',
  'Gardening',
  'Hair Care',
  'Health & Wellness',
  'Home Decor',
  'Interior Design',
  'Investing',
  'Language Learning',
  'Lifestyle',
  'Makeup',
  'Memes',
  'Motivation',
  'Music',
  'News & Politics',
  'Parenting',
  'Pets & Animals',
  'Photography',
  'Real Estate',
  'Singing',
  'Skincare',
  'Sports',
  'Tech',
  'Travel',
  'Videography',
  'Vlogging',
  'Yoga',
];

/// The canonical spelling of [raw] when it matches a category
/// ignoring case, otherwise the trimmed raw value unchanged (a legacy
/// free-text category keeps its own wording). Empty stays empty.
String canonicalCreatorCategory(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  for (final c in creatorCategories) {
    if (c.toLowerCase() == value.toLowerCase()) return c;
  }
  return value;
}

/// Picker options for a category dropdown: the canonical list, plus
/// the creator's current value first when it is a legacy value not
/// in the list, so editing never drops what is already stored.
List<String> creatorCategoryOptions(String? current) {
  final value = (current ?? '').trim();
  if (value.isEmpty || creatorCategories.contains(value)) {
    return creatorCategories;
  }
  return [value, ...creatorCategories];
}

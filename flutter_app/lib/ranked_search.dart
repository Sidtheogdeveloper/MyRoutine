import 'models.dart';

final _words = RegExp(r'[\p{L}\p{N}*]+', unicode: true);
const _filler = {
  'a',
  'an',
  'the',
  'for',
  'with',
  'workout',
  'workouts',
  'exercise',
  'exercises',
};
const _aliases = {
  'db': 'dumbbell',
  'dumbbells': 'dumbbell',
  'pec': 'chest',
  'pecs': 'chest',
  'pectoral': 'chest',
  'pectorals': 'chest',
  'flyes': 'fly',
  'flies': 'fly',
  'abs': 'core',
  'abdominal': 'core',
  'abdominals': 'core',
  'bi': 'biceps',
  'tri': 'triceps',
  'quads': 'quadriceps',
  'quad': 'quadriceps',
  'delt': 'shoulder',
  'delts': 'shoulder',
  'shoulders': 'shoulder',
  'bodyweight': 'calisthenics',
  'jogging': 'running',
  'jog': 'running',
  'biking': 'cycling',
};

List<String> _tokens(String text) => _words
    .allMatches(text.toLowerCase())
    .map((match) => match.group(0)!)
    .toList();

String _canonical(String word) => _aliases[word] ?? word;

class RankedSearch {
  RankedSearch(String input)
    : _queries = input
          .replaceAll('.*', '*')
          .split('|')
          .take(6)
          .map((part) => _tokens(String.fromCharCodes(part.runes.take(100))))
          .map(
            (words) => words
                .where((word) => word.replaceAll('*', '').isNotEmpty)
                .take(12)
                .toList(),
          )
          .where((words) => words.isNotEmpty)
          .toList();

  final List<List<String>> _queries;
  bool get active => _queries.isNotEmpty;

  int score(String title, [String details = '']) {
    if (!active) return 1;
    final titleWords = _tokens(title);
    final detailWords = _tokens(details);
    final normalizedTitle = titleWords.join(' ');
    var best = 0;
    for (final query in _queries) {
      final significant = query
          .where((word) => !_filler.contains(word))
          .toList();
      final terms = significant.isEmpty ? query : significant;
      var rank = 0;
      for (final term in terms.toSet()) {
        var match = 0;
        for (final word in titleWords) {
          final weight = _match(term, word);
          if (weight > 0 && weight + 12 > match) match = weight + 12;
        }
        for (final word in detailWords) {
          final weight = _match(term, word);
          if (weight > match) match = weight;
        }
        if (match == 0) {
          rank = 0;
          break;
        }
        rank += match;
      }
      if (rank == 0) continue;
      final phrase = terms.join(' ');
      if (normalizedTitle == phrase) {
        rank += 120;
      } else if (normalizedTitle.startsWith(phrase)) {
        rank += 70;
      } else if (normalizedTitle.contains(phrase)) {
        rank += 28;
      }
      if (rank > best) best = rank;
    }
    return best;
  }

  int _match(String term, String word) {
    if (term == word) return 36;
    if (term.contains('*')) {
      var offset = 0;
      var startsWord = true;
      for (final part in term.split('*').where((part) => part.isNotEmpty)) {
        final found = word.indexOf(part, offset);
        if (found < 0) return 0;
        if (offset == 0) startsWord = found == 0;
        offset = found + part.length;
      }
      return startsWord ? 24 : 12;
    }
    if (_canonical(term) == _canonical(word)) return 30;
    if (word.startsWith(term)) return 24;
    if (word.contains(term)) return 12;
    return 0;
  }
}

String exerciseSearchText(Json entry, [Json? catalogEntry]) => [
  for (final source in [entry, ?catalogEntry])
    for (final key in [
      'name',
      'muscle',
      'secondary',
      'equipment',
      'pattern',
      'type',
      'mode',
      'notes',
    ])
      if (source[key] != null) source[key],
].join(' ');

List<Json> searchWorkoutTemplates(
  List<Json> templates,
  RankedSearch search,
  List<Json> catalog,
) {
  final known = {for (final entry in catalog) entry['id']: entry};
  final matches =
      [
        for (final (index, item) in templates.indexed)
          (
            item: item,
            index: index,
            score: search.score(
              item['name']?.toString() ?? '',
              rows(item['entries'])
                  .map((entry) => exerciseSearchText(entry, known[entry['id']]))
                  .join(' '),
            ),
          ),
      ].where((item) => item.score > 0).toList()..sort((a, b) {
        final rank = b.score.compareTo(a.score);
        return rank == 0 ? a.index.compareTo(b.index) : rank;
      });
  return matches.map((item) => item.item).toList();
}

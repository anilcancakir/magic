import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

class _Row extends Model {
  @override
  String get table => 'rows';

  @override
  String get resource => 'rows';

  @override
  List<String> get fillable => ['id', 'seen_at', 'born_on'];

  @override
  Map<String, dynamic> get casts => const {
    'seen_at': 'datetime',
    'born_on': 'date',
  };
}

class _Rows extends Repository<_Row> {
  @override
  String get resource => 'rows';

  @override
  _Row Function(Map<String, dynamic>) get fromMap =>
      (Map<String, dynamic> map) => _Row()
        ..setRawAttributes(map, sync: true)
        ..exists = true;
}

void main() {
  test('a refetch of what was patched in notifies nothing', () {
    final _Rows repo = _Rows();
    repo.upsertFromShow(repo.fromMap({'id': '1'}));
    const Map<String, dynamic> answer = {
      'seen_at': '2026-01-01T11:00:00.000000Z',
      'born_on': '1994-03-14T00:00:00.000000Z',
    };
    repo.patch('1', answer);
    int notifies = 0;
    repo.addListener(() => notifies++);

    repo.upsertFromShow(repo.fromMap({'id': '1', ...answer}));

    expect(notifies, 0);
  });

  test('a refetch with another time or day notifies', () {
    for (final Map<String, dynamic> changed in [
      {'seen_at': '2026-01-01T11:00:00.001Z', 'born_on': '1994-03-14'},
      {'seen_at': '2026-01-01T11:00:00.000Z', 'born_on': '1994-03-15'},
      {'seen_at': 'soon', 'born_on': '1994-03-14'},
    ]) {
      final _Rows repo = _Rows();
      repo.upsertFromShow(
        repo.fromMap({
          'id': '1',
          'seen_at': '2026-01-01T11:00:00.000Z',
          'born_on': '1994-03-14',
        }),
      );
      int notifies = 0;
      repo.addListener(() => notifies++);

      repo.upsertFromShow(repo.fromMap({'id': '1', ...changed}));

      expect(notifies, 1, reason: '$changed');
    }
  });
}

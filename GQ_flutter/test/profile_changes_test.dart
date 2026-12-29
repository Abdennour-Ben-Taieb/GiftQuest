import 'package:flutter_test/flutter_test.dart';
import 'package:giftquest_flutter/utils/profile_changes.dart';

void main() {
  const before = (name: 'Sam Doe', nickname: 'Sam', photoUrl: 'old');

  test('nothing changed', () {
    expect(changedProfileFields(before, before), isEmpty);
  });

  test('only the changed name is included', () {
    expect(
      changedProfileFields(before, (
        name: 'Sam Roe',
        nickname: 'Sam',
        photoUrl: 'old',
      )),
      {'name': 'Sam Roe'},
    );
  });

  test('only the changed nickname is included', () {
    expect(
      changedProfileFields(before, (
        name: 'Sam Doe',
        nickname: 'Sammy',
        photoUrl: 'old',
      )),
      {'nickname': 'Sammy'},
    );
  });

  test('a new photo', () {
    expect(
      changedProfileFields(before, (
        name: 'Sam Doe',
        nickname: 'Sam',
        photoUrl: 'new',
      )),
      {'photoUrl': 'new'},
    );
  });

  test('a removed photo is written as null', () {
    final changes = changedProfileFields(before, (
      name: 'Sam Doe',
      nickname: 'Sam',
      photoUrl: null,
    ));
    expect(changes, {'photoUrl': null});
    expect(changes.containsKey('photoUrl'), isTrue);
  });

  test('everything at once', () {
    expect(
      changedProfileFields(before, (
        name: 'Alex Roe',
        nickname: 'Alex',
        photoUrl: 'new',
      )),
      {'name': 'Alex Roe', 'nickname': 'Alex', 'photoUrl': 'new'},
    );
  });

  test('names are trimmed', () {
    expect(
      changedProfileFields(before, (
        name: '  Sam Roe ',
        nickname: ' Sam ',
        photoUrl: 'old',
      )),
      {'name': 'Sam Roe'},
    );
  });

  test('spaces around a stored name are not a change', () {
    expect(
      changedProfileFields(
        (name: ' Sam Doe', nickname: 'Sam ', photoUrl: null),
        (name: ' Sam Doe', nickname: 'Sam ', photoUrl: null),
      ),
      isEmpty,
    );
  });

  test('an emptied name is a change', () {
    expect(
      changedProfileFields(before, (
        name: ' ',
        nickname: 'Sam',
        photoUrl: 'old',
      )),
      {'name': ''},
    );
  });

  test('an empty photo URL means no photo', () {
    expect(
      changedProfileFields(
        (name: 'Sam Doe', nickname: 'Sam', photoUrl: ''),
        (name: 'Sam Doe', nickname: 'Sam', photoUrl: null),
      ),
      isEmpty,
    );
  });
}

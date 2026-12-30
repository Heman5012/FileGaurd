import 'dart:io';

import 'package:fileguard/services/face_service.dart';
import 'package:fileguard/services/vault_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects names that could leave the vault', () {
    expect(validName('Reports'), isTrue);
    expect(validName('..'), isFalse);
    expect(validName('a/b'), isFalse);
    expect(validName('   '), isFalse);
  });

  test('does not overwrite files with the same name', () {
    final used = {'a.txt', 'a (1).txt'};
    expect(uniqueName('a.txt', used.contains), 'a (2).txt');
    expect(uniqueName('b.txt', used.contains), 'b.txt');
  });

  test('categorizes files by extension', () {
    expect(categoryForPath('/vault/photo.jpg'), FileCategory.images);
    expect(categoryForPath('/vault/clip.mp4'), FileCategory.videos);
    expect(categoryForPath('/vault/song.mp3'), FileCategory.audio);
    expect(categoryForPath('/vault/report.pdf'), FileCategory.documents);
    expect(categoryForPath('/vault/archive.zip'), FileCategory.others);
  });

  test('formats file sizes cleanly', () {
    expect(formatFileSize(512), '512 B');
    expect(formatFileSize(2048), '2.0 KB');
    expect(formatFileSize(1024 * 1024 * 3), '3.0 MB');
  });

  test('sorts directories before files by name', () {
    final vault = VaultService();
    final items = <FileSystemEntity>[
      File('/tmp/zebra.txt'),
      Directory('/tmp/alpha'),
      File('/tmp/apple.txt'),
    ];
    final sorted = vault.sortEntities(items, sortBy: SortBy.name);
    expect(nameOf(sorted[0]), 'alpha');
    expect(nameOf(sorted[1]), 'apple.txt');
    expect(nameOf(sorted[2]), 'zebra.txt');
  });

  test('matchTwoEmbeddings requires two different matching people', () {
    final service = FaceService();
    final personA = [1.0, 0.0, 0.0];
    final personB = [0.0, 1.0, 0.0];
    final stranger = [0.0, 0.0, 1.0];

    // Direct and swapped order both pass when both people match.
    expect(service.matchTwoEmbeddings([personA, personB], [personA, personB]), isNull);
    expect(service.matchTwoEmbeddings([personB, personA], [personA, personB]), isNull);

    // Same person twice cannot count as two different people.
    expect(
      service.matchTwoEmbeddings([personA, personA], [personA, personB]),
      isNotNull,
    );

    // Wrong person is rejected.
    expect(
      service.matchTwoEmbeddings([personA, stranger], [personA, personB]),
      isNotNull,
    );
  });
}

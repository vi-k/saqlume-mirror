import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/project/git_presence.dart';

/// Whether a folder is in a git repository (task 593).
void main() {
  late String root;
  late String project;

  /// A git directory at [path], as git makes one.
  void gitAt(String path) {
    Directory('$path/objects').createSync(recursive: true);
    Directory('$path/refs').createSync();
    File('$path/HEAD').writeAsStringSync('ref: refs/heads/main\n');
  }

  setUp(() {
    final temporary = Directory.systemTemp.createTempSync('git_presence_test');
    addTearDown(() => temporary.deleteSync(recursive: true));
    root = temporary.resolveSymbolicLinksSync();
    project = '$root/p';
    Directory('$project/lib/src').createSync(recursive: true);
  });

  group('gitHolderOf', () {
    test('is the folder with .git, from it and from any folder under it', () {
      expect(gitHolderOf(project), isNull);
      gitAt('$project/.git');
      expect(gitHolderOf(project), project);
      expect(gitHolderOf('$project/lib/src'), project);
      expect(gitHolderOf(root), isNull);
    });

    test('is a worktree by its .git file, and a bare repository itself', () {
      File('$project/.git').writeAsStringSync('gitdir: /elsewhere\n');
      expect(gitHolderOf('$project/lib'), project);
      gitAt('$root/bare.git');
      expect(gitHolderOf('$root/bare.git'), '$root/bare.git');
    });

    test('is none for a .git that git did not finish', () {
      Directory('$project/.git/objects').createSync(recursive: true);
      Directory('$project/.git/refs').createSync();
      expect(gitHolderOf(project), isNull);
      File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      expect(gitHolderOf(project), project);
    });
  });

  group('GitPresence', () {
    late Map<String, StreamController<FolderEvent>> watched;
    late int told;

    GitPresence presence({String? home}) {
      watched = {};
      told = 0;
      return GitPresence(
        home: home,
        watch: (folder) => (watched[folder] = StreamController<FolderEvent>(
          onCancel: () => watched.remove(folder),
        )).stream,
      )..addListener(() => told++);
    }

    void touch(String folder, String name) =>
        watched[folder]!.add((path: '$folder/$name', destination: null));

    test('says what is so at once and tells nobody of it', () {
      final subject = presence();
      expect(subject.found, isFalse);
      subject.follow({project});
      expect(subject.found, isFalse);
      gitAt('$root/other/.git');
      subject.follow({project, '$root/other'});
      expect(subject.found, isTrue, reason: 'one of the two is enough');
      subject.follow({project});
      expect(subject.found, isFalse);
      expect(told, 0);
      subject.dispose();
      expect(watched, isEmpty);
    });

    test('hears a repository made, and one taken away', () {
      fakeAsync((async) {
        final subject = presence()..follow({project});
        gitAt('$project/.git');
        touch(project, 'readme.md');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isFalse, reason: 'no word of .git');
        touch(project, '.git');
        touch(project, '.git');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isTrue);
        expect(told, 1);

        Directory('$project/.git').deleteSync(recursive: true);
        touch(project, '.git');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isFalse);
        expect(told, 2);
        subject.dispose();
      });
    });

    test('hears one git had not finished when .git came', () {
      fakeAsync((async) {
        final subject = presence()..follow({project});
        Directory('$project/.git').createSync();
        touch(project, '.git');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isFalse);
        gitAt('$project/.git');
        touch('$project/.git', 'HEAD');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isTrue);
        expect(watched.keys, [project]);
        subject.dispose();
      });
    });

    test('from a folder of a repository hears the one with .git', () {
      fakeAsync((async) {
        gitAt('$project/.git');
        final subject = presence()..follow({'$project/lib/src'});
        expect(subject.found, isTrue);
        expect(watched.keys, [project]);
        Directory('$project/.git').deleteSync(recursive: true);
        touch(project, '.git');
        async.elapse(const Duration(seconds: 1));
        expect(subject.found, isFalse);
        subject.dispose();
      });
    });

    test('again reads now, and tells of a change alone', () {
      final subject = presence()..follow({project});
      subject.again();
      expect(told, 0);
      gitAt('$project/.git');
      subject.again();
      expect(subject.found, isTrue);
      expect(told, 1);
      subject.dispose();
      subject.again();
      expect(told, 1);
    });

    test('watches neither the home folder nor the root of the disk', () {
      final subject = presence(home: root)..follow({root, '/'});
      expect(watched, isEmpty);
      subject.dispose();
    });
  });
}

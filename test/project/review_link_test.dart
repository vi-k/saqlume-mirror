import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/review_link.dart';
import 'package:saqlume/project/worktree_list.dart';

void main() {
  ReviewLink? read(String address) => reviewLink(Uri.parse(address));

  test('a pull request of GitHub, whatever stands after its number', () {
    const link = (
      host: RepoHost.gitHub,
      server: 'github.com',
      project: 'owner/some.repo',
      number: 12,
    );
    for (final end in ['', '/', '/files', '#issuecomment-1', '?w=1']) {
      expect(read('https://github.com/owner/some.repo/pull/12$end'), link);
    }
    expect('${reviewPage(link)}', 'https://github.com/owner/some.repo/pull/12');
    expect(reviewNumber(link), '#12');
  });

  test('a merge request of GitLab on any server, in groups of groups, its '
      'port kept', () {
    const link = (
      host: RepoHost.gitLab,
      server: 'git.example.com:8443',
      project: 'group/sub/project',
      number: 2545,
    );
    const page =
        'https://git.example.com:8443/group/sub/project/-/merge_requests/2545';
    for (final end in ['', '/diffs', '#note_3', '/pipelines?x=1']) {
      expect(read('$page$end'), link);
    }
    expect('${reviewPage(link)}', page);
    expect(reviewNumber(link), '!2545');
    expect(
      read('https://gitlab.com:443/a/b/-/merge_requests/1')?.server,
      'gitlab.com',
    );
  });

  test('any other page is none', () {
    for (final address in [
      'http://github.com/o/r/pull/1',
      'http://gitlab.com/o/r/-/merge_requests/1',
      'https://github.com/o/r/issues/1',
      'https://github.com/o/r/pull/one',
      'https://github.com/o/r/pull/0',
      'https://github.com/o/pull/1',
      'https://github.com/o/../pull/1',
      'https://gitlab.com/o/-/merge_requests/1',
      'https://gitlab.com/o/r/-/merge_requests',
      'https://gitlab.com/o/r/-/merge_requests/new',
      'https://gitlab.com/o/r/-/issues/1',
      'https://gitlab.com/o/%2e%2e%2fr/-/merge_requests/1',
      'https://gitlab.com@evil.com/o/r/-/merge_requests/1',
      'https://example.atlassian.net/browse/TEZ-1',
      'https://gitlab.com',
    ]) {
      expect(read(address), isNull, reason: address);
    }
  });
}

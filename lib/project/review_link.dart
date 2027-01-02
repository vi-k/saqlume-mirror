import 'worktree_list.dart';

/// A merge request of GitLab or a pull request of GitHub, by its page: the
/// [server], with its port where the address has one, the [project]'s path
/// on it and the request's [number].
typedef ReviewLink = ({
  RepoHost host,
  String server,
  String project,
  int number,
});

/// The request [address] opens, the page of one or anything under it; null
/// for any other page (task 645).
///
/// A request of GitLab is known by its path, on any server: whether the
/// server is asked is its login's to say (`ReviewStates`). By https alone: a
/// login goes by no other way.
ReviewLink? reviewLink(Uri address) {
  if (!address.isScheme('https') || address.host.isEmpty) return null;
  // A name before the server is a phishing address' trick, no page's.
  if (address.userInfo.isNotEmpty) return null;
  final List<String> parts;
  try {
    parts = address.pathSegments;
  } on FormatException {
    return null;
  }
  final server = address.authority.toLowerCase();
  if (server == 'github.com') {
    if (parts case [final owner, final name, 'pull', final said, ...]
        when _named([owner, name])) {
      return _link(RepoHost.gitHub, server, '$owner/$name', said);
    }
    return null;
  }
  final dash = parts.indexOf('-');
  if (dash < 2 || parts.length < dash + 3) return null;
  final project = parts.sublist(0, dash);
  if (parts[dash + 1] != 'merge_requests' || !_named(project)) return null;
  return _link(RepoHost.gitLab, server, project.join('/'), parts[dash + 2]);
}

ReviewLink? _link(RepoHost host, String server, String project, String said) {
  final number = _digits.hasMatch(said) ? int.tryParse(said) : null;
  return number == null || number == 0
      ? null
      : (host: host, server: server, project: project, number: number);
}

/// Names a project's path is made of: it goes into the address of an ask.
bool _named(List<String> parts) =>
    parts.every((part) => _name.hasMatch(part) && part != '.' && part != '..');

final _name = RegExp(r'^[\p{L}\p{N}_.+-]+$', unicode: true);
final _digits = RegExp(r'^[0-9]{1,15}$');

/// The request's page.
Uri reviewPage(ReviewLink link) => switch (link.host) {
  RepoHost.gitHub => Uri.parse(
    'https://${link.server}/${link.project}/pull/${link.number}',
  ),
  RepoHost.gitLab => Uri.parse(
    'https://${link.server}/${link.project}/-/merge_requests/${link.number}',
  ),
};

/// How the request is written: `!12` on GitLab, `#12` on GitHub.
String reviewNumber(ReviewLink link) => switch (link.host) {
  RepoHost.gitHub => '#${link.number}',
  RepoHost.gitLab => '!${link.number}',
};

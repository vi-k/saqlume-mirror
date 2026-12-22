// What a page of an html tab may do, as on the Mac (`HtmlPage.stays` in
// macos/Runner/HtmlPage.swift): pure functions of addresses, tested by
// test/page_policy_test.cpp (task 410).
#pragma once

#include <QFileInfo>
#include <QString>
#include <QUrl>

namespace page_policy {

// An address that is no place of its own: `about:`, `data:`, `blob:`,
// `javascript:`.
inline bool IsBlank(const QUrl& url) {
  const QString scheme = url.scheme().toLower();
  return scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "javascript";
}

// The path of a file with its links resolved, or as it is written when it
// is not there to resolve.
inline QString Resolved(const QString& path) {
  const QString canonical = QFileInfo(path).canonicalFilePath();
  return canonical.isEmpty() ? QFileInfo(path).absoluteFilePath() : canonical;
}

// Whether the page goes to [url] itself rather than give it away: a frame
// inside the page loads what it loads; the page's own window goes only
// within its [file] (an anchor, its own load, a reload) and to the blank and
// inline addresses a script makes. Anything else goes to the window, which
// opens it as a Ctrl-click in a console does.
inline bool Stays(const QUrl& url, bool main_frame, const QString& file) {
  if (!main_frame) return true;
  if (url.isEmpty() || IsBlank(url)) return true;
  if (!url.isLocalFile() || file.isEmpty()) return false;
  return Resolved(url.toLocalFile()) == Resolved(file);
}

// Whether a request of the page may read [url]: anything but a file, and a
// file inside [root], the root of the page's git checkout or its own folder.
// A page in `deck/local/` reads `../assets/…`, not the whole disk.
inline bool MayRead(const QUrl& url, const QString& root) {
  if (!url.isLocalFile()) return true;
  if (root.isEmpty()) return false;
  const QString path = Resolved(url.toLocalFile());
  QString inside = Resolved(root);
  if (path == inside) return true;
  if (!inside.endsWith('/')) inside += '/';
  return path.startsWith(inside);
}

// Whether [place] is a place in a page's address: its parameters and its
// section, `?…#…`, either alone, as `location.search + location.hash` gives
// them or a link names them (task 406; `isPagePlace` in Dart).
inline bool IsPlace(const QString& place) {
  return place.size() > 1 && (place.startsWith('?') || place.startsWith('#'));
}

// The address of [file] at [anchor], a place in it ([IsPlace]), as the
// address writes it; the file's own when there is none.
inline QUrl Address(const QString& file, const QString& anchor) {
  QUrl url = QUrl::fromLocalFile(file);
  if (!IsPlace(anchor)) return url;
  const qsizetype mark = anchor.indexOf('#');
  const QString fragment = mark < 0 ? QString() : anchor.mid(mark + 1);
  const QString query =
      anchor.startsWith('?') ? anchor.mid(1, mark < 0 ? -1 : mark - 1) : QString();
  if (!query.isEmpty()) url.setQuery(query, QUrl::TolerantMode);
  if (!fragment.isEmpty()) url.setFragment(fragment, QUrl::TolerantMode);
  return url;
}

}  // namespace page_policy

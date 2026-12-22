// The rules of page_policy.h (task 410): where a page goes itself, what it
// may read, and the address it loads at.
#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QtTest>

#include "../page_policy.h"

using namespace page_policy;

class PagePolicyTest : public QObject {
  Q_OBJECT

 private slots:
  void blankAddresses() {
    QVERIFY(IsBlank(QUrl("about:blank")));
    QVERIFY(IsBlank(QUrl("data:text/html,hi")));
    QVERIFY(IsBlank(QUrl("blob:file:///x")));
    QVERIFY(IsBlank(QUrl("JavaScript:void(0)")));
    QVERIFY(!IsBlank(QUrl("https://example.com")));
    QVERIFY(!IsBlank(QUrl("file:///tmp/a.html")));
  }

  void framesLoadWhatTheyLoad() {
    QVERIFY(Stays(QUrl("https://example.com"), false, "/tmp/a.html"));
  }

  void thePageStaysInItsFile() {
    QVERIFY(Stays(QUrl("file:///tmp/a.html"), true, "/tmp/a.html"));
    QVERIFY(Stays(QUrl("file:///tmp/a.html#part"), true, "/tmp/a.html"));
    QVERIFY(Stays(QUrl("about:blank"), true, "/tmp/a.html"));
    QVERIFY(Stays(QUrl(), true, "/tmp/a.html"));
  }

  void anywhereElseGoesToTheWindow() {
    QVERIFY(!Stays(QUrl("file:///tmp/b.html"), true, "/tmp/a.html"));
    QVERIFY(!Stays(QUrl("https://example.com"), true, "/tmp/a.html"));
    QVERIFY(!Stays(QUrl("mailto:someone@example.com"), true, "/tmp/a.html"));
  }

  void aLinkToTheFileIsTheFile() {
    QTemporaryDir dir;
    QVERIFY(dir.isValid());
    const QString file = dir.filePath("a.html");
    QFile out(file);
    QVERIFY(out.open(QIODevice::WriteOnly));
    out.close();
    const QString link = dir.filePath("b.html");
    QVERIFY(QFile::link(file, link));
    QVERIFY(Stays(QUrl::fromLocalFile(link), true, file));
  }

  void readsOnlyInsideItsRoot() {
    QTemporaryDir dir;
    QVERIFY(dir.isValid());
    QVERIFY(QDir(dir.path()).mkpath("deck/local"));
    QVERIFY(QDir(dir.path()).mkpath("assets"));
    const QString root = dir.path();
    QVERIFY(MayRead(QUrl::fromLocalFile(dir.filePath("assets/a.css")), root));
    QVERIFY(MayRead(QUrl::fromLocalFile(dir.filePath("deck/local/../../assets/a.css")), root));
    QVERIFY(MayRead(QUrl::fromLocalFile(root), root));
    QVERIFY(!MayRead(QUrl::fromLocalFile("/etc/passwd"), root));
    QVERIFY(!MayRead(QUrl::fromLocalFile(dir.filePath("../outside.css")), root));
    QVERIFY(!MayRead(QUrl::fromLocalFile(root + "-twin/a.css"), root));
    QVERIFY(MayRead(QUrl("https://example.com/a.css"), root));
    QVERIFY(MayRead(QUrl("data:text/css,a"), root));
  }

  void aLinkOutOfTheRootIsOutside() {
    QTemporaryDir dir, other;
    QVERIFY(dir.isValid() && other.isValid());
    QFile out(other.filePath("secret.txt"));
    QVERIFY(out.open(QIODevice::WriteOnly));
    out.close();
    QVERIFY(QFile::link(other.filePath("secret.txt"), dir.filePath("secret.txt")));
    QVERIFY(!MayRead(QUrl::fromLocalFile(dir.filePath("secret.txt")), dir.path()));
  }

  void addressCarriesTheAnchor() {
    QCOMPARE(Address("/tmp/a.html", "#part").toString(), QString("file:///tmp/a.html#part"));
    QCOMPARE(Address("/tmp/a.html", "#").toString(), QString("file:///tmp/a.html"));
    QCOMPARE(Address("/tmp/a.html", "").toString(), QString("file:///tmp/a.html"));
    QCOMPARE(Address("/tmp/a b.html", "").toLocalFile(), QString("/tmp/a b.html"));
    // Task 406: the page's parameters, alone or before its section.
    QCOMPARE(Address("/tmp/a.html", "?lang=ru").toString(), QString("file:///tmp/a.html?lang=ru"));
    QCOMPARE(Address("/tmp/a.html", "?lang=ru#/3").toString(QUrl::FullyEncoded),
             QString("file:///tmp/a.html?lang=ru#/3"));
    QCOMPARE(Address("/tmp/a.html", "#%D0%B0").toString(QUrl::FullyEncoded),
             QString("file:///tmp/a.html#%D0%B0"));
    QCOMPARE(Address("/tmp/a.html", "?").toString(), QString("file:///tmp/a.html"));
    QVERIFY(IsPlace("?x"));
    QVERIFY(IsPlace("#x"));
    QVERIFY(!IsPlace("x#y"));
  }
};

QTEST_GUILESS_MAIN(PagePolicyTest)
#include "page_policy_test.moc"

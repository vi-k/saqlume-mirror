// saqlume-page: the pages of a window's html tabs on Linux (task 410), one
// program for all of them. The window draws its one top-level window inside
// a tab through a nested Wayland compositor (packages/wayland_native_view)
// and tells it, a JSON line on stdin each, which page to open, show, close,
// reload or edit; it answers on stdout. See the task's design.md, §2.
//
//   stdin:  {"open": key, "path", "root", "place", "anchor"}  {"show": key}
//           {"close": key}  {"reload": [keys]}  {"edit": action}  {"quit": true}
//           {"go": key, "at"}  (a place in the page's file, `?…#…`: task 406)
//           {"script": key, "text"}  (the remarks on the page: task 647)
//   stdout: {"shown": key}  {"place": key, "at", "anchor"}  {"go": address}
//           {"esc": key}  {"marks": key, "said"}  (a line of that script)
//
// stderr carries what happened, never a page's text or address: it goes to
// the window's journal.
//
// `saqlume-page --check` exits 0 at once: the loader starts the program only
// where Qt WebEngine is, so the window asks this before it offers a tab.

#include <unistd.h>

#include <QApplication>
#include <QElapsedTimer>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeyEvent>
#include <QMap>
#include <QSocketNotifier>
#include <QStackedWidget>
#include <QTimer>
#include <QWebEngineNewWindowRequest>
#include <QWebEnginePage>
#include <QWebEngineProfile>
#include <QWebEngineScript>
#include <QWebEngineScriptCollection>
#include <QWebEngineSettings>
#include <QWebEngineUrlRequestInfo>
#include <QWebEngineUrlRequestInterceptor>
#include <QWebEngineView>
#include <cstdio>
#include <functional>

#include "page_policy.h"

namespace {

// How long a page shown before it has loaded may keep its tab on the tab's
// ground: a page that loads from far away shows what it has by then.
constexpr int kShownAtMostMs = 1500;

// The mark the place script's lines carry on the page's console.
const QString kPlaceMark = QStringLiteral("saqlume-place:");

// The script that tells the page's place, at most every 300 ms while it
// scrolls and when its anchor changes, as on the Mac
// (`PageWebView.placeScript`).
const char kPlaceScript[] = R"((() => {
  let due = null;
  const tell = () => {
    due = null;
    console.info('saqlume-place:' + JSON.stringify(
      {place: Math.round(window.scrollY),
       anchor: location.search + location.hash}));
  };
  const soon = () => { if (due === null) due = setTimeout(tell, 300); };
  addEventListener('scroll', soon, {passive: true});
  addEventListener('hashchange', soon);
})();)";

const QString kEscMark = QStringLiteral("saqlume-esc");

// The script that tells an Esc the page did not take: seen once the press
// has gone through all of the page's own listeners, and only if none of them
// called it off. Qt WebEngine did not give such a press back to the view's
// parent on the stand (Qt 6.10), so the window never heard it.
const char kEscScript[] = R"((() => {
  addEventListener('keydown', (event) => {
    if (event.key !== 'Escape' || event.ctrlKey || event.altKey ||
        event.shiftKey || event.metaKey) return;
    setTimeout(() => {
      if (!event.defaultPrevented) console.info('saqlume-esc');
    }, 0);
  }, true);
})();)";

// The mark the lines of the remarks' script carry on the page's console
// (lib/window/page_marks_script.dart), and the word, before that script is
// there, that a page has its elements.
const QString kMarksMark = QStringLiteral("saqlume-marks:");
const char kMarksReadyScript[] = R"(console.info('saqlume-marks:{"kind":"ready"}');)";

void Say(const QJsonObject& line) {
  const QByteArray out = QJsonDocument(line).toJson(QJsonDocument::Compact) + '\n';
  fwrite(out.constData(), 1, static_cast<size_t>(out.size()), stdout);
  fflush(stdout);
}

void Note(const char* what) { fprintf(stderr, "saqlume-page: %s\n", what); }

// Lets a page read files only inside its root (page_policy::MayRead).
class RootGuard : public QWebEngineUrlRequestInterceptor {
 public:
  RootGuard(QString root, QObject* parent)
      : QWebEngineUrlRequestInterceptor(parent), root_(std::move(root)) {}

  void interceptRequest(QWebEngineUrlRequestInfo& info) override {
    if (!page_policy::MayRead(info.requestUrl(), root_)) info.block(true);
  }

 private:
  QString root_;
};

// A page: its file, its root, where it was read, and what it tells.
class Page : public QWebEnginePage {
 public:
  Page(QString key, QString file, QString root, int place, QString anchor,
       QWebEngineProfile* profile, QObject* parent)
      : QWebEnginePage(profile, parent),
        key_(std::move(key)),
        file_(std::move(file)),
        root_(std::move(root)),
        place_(place),
        anchor_(std::move(anchor)) {
    setUrlRequestInterceptor(new RootGuard(root_, this));
    QWebEngineScript script;
    script.setName("saqlume-place");
    script.setSourceCode(QString::fromUtf8(kPlaceScript));
    script.setInjectionPoint(QWebEngineScript::DocumentReady);
    script.setRunsOnSubFrames(false);
    script.setWorldId(QWebEngineScript::ApplicationWorld);
    scripts().insert(script);
    QWebEngineScript esc;
    esc.setName("saqlume-esc");
    esc.setSourceCode(QString::fromUtf8(kEscScript));
    esc.setInjectionPoint(QWebEngineScript::DocumentCreation);
    esc.setRunsOnSubFrames(true);
    esc.setWorldId(QWebEngineScript::ApplicationWorld);
    scripts().insert(esc);
    QWebEngineScript ready;
    ready.setName("saqlume-marks-ready");
    ready.setSourceCode(QString::fromUtf8(kMarksReadyScript));
    ready.setInjectionPoint(QWebEngineScript::DocumentReady);
    ready.setRunsOnSubFrames(false);
    ready.setWorldId(QWebEngineScript::ApplicationWorld);
    scripts().insert(ready);
    connect(this, &QWebEnginePage::loadStarted, this, [this] { loading_ = true; });
    connect(this, &QWebEnginePage::loadFinished, this, [this](bool) {
      loading_ = false;
      Loaded();
    });
    connect(this, &QWebEnginePage::renderProcessTerminated, this,
            [this](RenderProcessTerminationStatus, int) {
              Note("a page's renderer ended; loading it again");
              Load();
            });
    connect(this, &QWebEnginePage::newWindowRequested, this,
            [](QWebEngineNewWindowRequest& request) {
              const QUrl url = request.requestedUrl();
              if (!url.isEmpty() && !page_policy::IsBlank(url)) Say({{"go", url.toString()}});
            });
  }

  const QString& key() const { return key_; }
  const QString& file() const { return file_; }
  bool loaded() const { return loaded_; }

  // Told once the page has loaded for the first time.
  std::function<void()> on_loaded;

  // Told of an Esc the page did not take.
  std::function<void()> on_esc;

  // A link elsewhere named [at], a place in the page's file (task 406): the
  // page goes there by its own way, as a link inside it would, a section
  // without a load; a load after its renderer ended loads it there, at its
  // top, before its script tells the place anew. A page still loading goes
  // there once it has loaded: a go then, by script or by a load anew, went
  // nowhere, the first load winning (seen on the stand, 2026-12-21).
  void Go(const QString& at) {
    const QUrl address = page_policy::Address(file_, at);
    if (address == QUrl::fromLocalFile(file_)) return;
    place_ = 0;
    anchor_ = at;
    due_ = -1;
    const QJsonArray wrapped{address.toString(QUrl::FullyEncoded)};
    const QString quoted =
        QString::fromUtf8(QJsonDocument(wrapped).toJson(QJsonDocument::Compact));
    // `["…"]` less its brackets: the address as a script's string.
    const QString script = QString("location.assign(%1)").arg(quoted.mid(1, quoted.size() - 2));
    if (loading_) {
      go_due_ = script;
      return;
    }
    runJavaScript(script);
  }

  // Loads the file anew at the place it was read last: its anchor, then its
  // scroll once it has loaded.
  void Load() {
    // Loading from here, not from loadStarted: that comes later, and a go
    // between them ran its script on no page (seen on the stand).
    loading_ = true;
    go_due_.clear();
    due_ = place_ > 0 ? place_ : -1;
    setUrl(page_policy::Address(file_, anchor_));
  }

 protected:
  bool acceptNavigationRequest(const QUrl& url, NavigationType, bool main_frame) override {
    if (page_policy::Stays(url, main_frame, file_)) return true;
    Say({{"go", url.toString()}});
    return false;
  }

  void javaScriptConsoleMessage(JavaScriptConsoleMessageLevel level, const QString& message,
                                int, const QString&) override {
    if (level != InfoMessageLevel) return;
    if (message == kEscMark) {
      if (on_esc) on_esc();
      return;
    }
    if (message.startsWith(kMarksMark)) {
      Say({{"marks", key_}, {"said", message.mid(kMarksMark.size())}});
      return;
    }
    if (!message.startsWith(kPlaceMark)) return;
    const QJsonObject told =
        QJsonDocument::fromJson(message.mid(kPlaceMark.size()).toUtf8()).object();
    if (!told.contains("place")) return;
    const int place = qMax(0, told["place"].toInt());
    QString anchor = told["anchor"].toString();
    if (!page_policy::IsPlace(anchor)) anchor.clear();
    if (place == place_ && anchor == anchor_) return;
    place_ = place;
    anchor_ = anchor;
    QJsonObject line{{"place", key_}, {"at", place}};
    if (!anchor.isEmpty()) line["anchor"] = anchor;
    Say(line);
  }

 private:
  void Loaded() {
    if (!go_due_.isEmpty()) runJavaScript(go_due_);
    go_due_.clear();
    if (due_ > 0) runJavaScript(QString("window.scrollTo(0, %1)").arg(due_));
    due_ = -1;
    if (!loaded_) {
      loaded_ = true;
      if (on_loaded) on_loaded();
    }
  }

  QString key_, file_, root_;
  int place_;
  QString anchor_;
  int due_ = -1;
  bool loaded_ = false;
  // Between a load's start and its end, and the script of a go that came
  // then, for its end ([Go]).
  bool loading_ = false;
  QString go_due_;
};

// The window's one top-level window: a page at a time. A key the shown page
// did not take comes back up here from its view: Esc of a fleeting tab.
class Stack : public QStackedWidget {
 public:
  std::function<void()> on_esc;

 protected:
  void keyPressEvent(QKeyEvent* event) override {
    if (event->key() == Qt::Key_Escape && event->modifiers() == Qt::NoModifier && on_esc) {
      on_esc();
      return;
    }
    QStackedWidget::keyPressEvent(event);
  }
};

class Pages {
 public:
  explicit Pages(QApplication* app) : app_(app) {
    // Its storage and cache by Qt's own paths, under the organization and
    // the name main() gives: $XDG_DATA_HOME/saqlume/page/QtWebEngine/pages
    // and $XDG_CACHE_HOME/saqlume/page/…, beside Qt's own shader cache.
    profile_ = new QWebEngineProfile("pages");
    profile_->setPersistentCookiesPolicy(QWebEngineProfile::ForcePersistentCookies);
    QWebEngineSettings* settings = profile_->settings();
    settings->setAttribute(QWebEngineSettings::LocalContentCanAccessRemoteUrls, true);
    settings->setAttribute(QWebEngineSettings::LocalContentCanAccessFileUrls, true);
    settings->setAttribute(QWebEngineSettings::JavascriptEnabled, true);
    stack_ = new Stack;
    stack_->setWindowTitle("saqlume-page");
    stack_->on_esc = [this] {
      if (Page* page = Shown()) Esc(page->key());
    };
    blank_ = new QWidget;
    stack_->addWidget(blank_);
    stack_->show();
  }

  void Heard(const QJsonObject& line) {
    if (line.contains("open")) {
      Open(line["open"].toString(), line["path"].toString(), line["root"].toString(),
           line["place"].toInt(-1), line["anchor"].toString());
    } else if (line.contains("show")) {
      Show(line["show"].toString());
    } else if (line.contains("close")) {
      Close(line["close"].toString());
    } else if (line.contains("reload")) {
      for (const QJsonValue key : line["reload"].toArray()) {
        if (QWebEngineView* view = views_.value(key.toString())) {
          view->page()->triggerAction(QWebEnginePage::ReloadAndBypassCache);
        }
      }
    } else if (line.contains("go")) {
      if (QWebEngineView* view = views_.value(line["go"].toString())) {
        static_cast<Page*>(view->page())->Go(line["at"].toString());
      }
    } else if (line.contains("script")) {
      if (QWebEngineView* view = views_.value(line["script"].toString())) {
        view->page()->runJavaScript(line["text"].toString(), QWebEngineScript::ApplicationWorld);
      }
    } else if (line.contains("edit")) {
      Edit(line["edit"].toString());
    } else if (line.contains("quit")) {
      Quit();
    }
  }

  // The window is closing, or has no html tab left: the pages go, then the
  // profile, which writes its cookies and storage to the disk as it goes.
  void Quit() {
    for (QWebEngineView* view : views_) delete view;
    views_.clear();
    delete stack_;
    stack_ = nullptr;
    delete profile_;
    profile_ = nullptr;
    app_->quit();
  }

 private:
  // Says an Esc of the page of [key] once: its script and the view's parent
  // may both hear the one press.
  void Esc(const QString& key) {
    if (last_esc_.isValid() && last_esc_.elapsed() < 200) return;
    last_esc_.start();
    Say({{"esc", key}});
  }

  Page* Shown() const {
    auto* view = qobject_cast<QWebEngineView*>(stack_->currentWidget());
    return view != nullptr ? static_cast<Page*>(view->page()) : nullptr;
  }

  void Open(const QString& key, const QString& path, const QString& root, int place,
            const QString& anchor) {
    if (key.isEmpty() || !path.startsWith('/') || !root.startsWith('/')) return;
    if (QWebEngineView* had = views_.value(key)) {
      if (static_cast<Page*>(had->page())->file() == path) return;
      Close(key);
    }
    auto* view = new QWebEngineView;
    auto* page = new Page(key, path, root, place, anchor, profile_, view);
    view->setPage(page);
    page->on_loaded = [this, key] {
      if (waiting_ == key) TellShown(key);
    };
    page->on_esc = [this, key] {
      if (Page* shown = Shown(); shown != nullptr && shown->key() == key) Esc(key);
    };
    views_.insert(key, view);
    stack_->addWidget(view);
    page->Load();
  }

  void Show(const QString& key) {
    QWebEngineView* view = views_.value(key);
    if (view == nullptr) return;
    stack_->setCurrentWidget(view);
    view->setFocus();
    if (static_cast<Page*>(view->page())->loaded()) {
      TellShown(key);
      return;
    }
    waiting_ = key;
    QTimer::singleShot(kShownAtMostMs, view, [this, key] {
      if (waiting_ == key) TellShown(key);
    });
  }

  void TellShown(const QString& key) {
    waiting_.clear();
    Say({{"shown", key}});
  }

  void Close(const QString& key) {
    QWebEngineView* view = views_.take(key);
    if (view == nullptr) return;
    if (waiting_ == key) waiting_.clear();
    if (stack_->currentWidget() == view) stack_->setCurrentWidget(blank_);
    stack_->removeWidget(view);
    delete view;
  }

  void Edit(const QString& action) {
    static const QMap<QString, QWebEnginePage::WebAction> kActions = {
        {"copy", QWebEnginePage::Copy},   {"cut", QWebEnginePage::Cut},
        {"paste", QWebEnginePage::Paste}, {"selectAll", QWebEnginePage::SelectAll},
        {"undo", QWebEnginePage::Undo},   {"redo", QWebEnginePage::Redo},
    };
    Page* page = Shown();
    if (page == nullptr || !kActions.contains(action)) return;
    page->triggerAction(kActions.value(action));
  }

  QApplication* app_;
  QElapsedTimer last_esc_;
  QWebEngineProfile* profile_ = nullptr;
  Stack* stack_ = nullptr;
  QWidget* blank_ = nullptr;
  QMap<QString, QWebEngineView*> views_;
  // The key shown before its page loaded: `shown` waits for its load.
  QString waiting_;
};

}  // namespace

int main(int argc, char** argv) {
  for (int i = 1; i < argc; ++i) {
    if (qstrcmp(argv[i], "--check") == 0) return 0;
  }
  // Where Qt keeps the program's files: $XDG_DATA_HOME/saqlume/page and
  // $XDG_CACHE_HOME/saqlume/page, Saqlume's own folders.
  QCoreApplication::setOrganizationName("saqlume");
  QCoreApplication::setApplicationName("page");
  QApplication app(argc, argv);
  // The window ends the program by `quit`; its last page closing must not.
  QApplication::setQuitOnLastWindowClosed(false);
  Pages pages(&app);

  QByteArray pending;
  QSocketNotifier input(STDIN_FILENO, QSocketNotifier::Read);
  QObject::connect(&input, &QSocketNotifier::activated, &app, [&] {
    char buffer[4096];
    const ssize_t n = read(STDIN_FILENO, buffer, sizeof(buffer));
    if (n <= 0) {
      // The window is gone without a word: end as `quit` would.
      input.setEnabled(false);
      Note("stdin closed");
      pages.Quit();
      return;
    }
    pending.append(buffer, static_cast<int>(n));
    int end;
    while ((end = pending.indexOf('\n')) >= 0) {
      const QByteArray line = pending.left(end);
      pending.remove(0, end + 1);
      QJsonParseError error;
      const QJsonDocument doc = QJsonDocument::fromJson(line, &error);
      if (error.error != QJsonParseError::NoError || !doc.isObject()) {
        Note("a line that is no JSON object");
        continue;
      }
      pages.Heard(doc.object());
    }
  });
  return app.exec();
}

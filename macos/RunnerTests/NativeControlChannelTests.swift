import Cocoa
import FlutterMacOS
import ServiceManagement
import UserNotifications
import XCTest

@testable import saqlume

final class NativeControlChannelTests: XCTestCase {
  func testItReportsTheHelperRegistrationStatusByItsWireName() {
    let cases: [(SMAppService.Status, String)] = [
      (.notRegistered, "not_registered"),
      (.enabled, "enabled"),
      (.requiresApproval, "requires_approval"),
      (.notFound, "not_found"),
    ]

    for (status, wireName) in cases {
      let world = World()
      world.helper.status = status

      XCTAssertEqual(world.call("helperStatus") as? String, wireName)
    }
  }

  /// A question about the registration does not stop the window.
  ///
  /// `SMAppService.status` is a synchronous request to the system's
  /// background-task service, and that service can take seconds: on
  /// 2026-12-11 the main thread stood for ten of them right after the window
  /// lost the helper and asked what was registered (task 263). So the channel
  /// returns at once and answers on the main thread when the system has.
  func testTheRegistrationQuestionsDoNotHoldTheMainThread() {
    for (method, service) in [
      ("helperStatus", \World.helper), ("mainAppLoginStatus", \World.mainApp),
    ] {
      let world = World()
      let system = world[keyPath: service]
      system.status = .enabled
      system.statusGate = DispatchSemaphore(value: 0)
      var answer: Any?
      var answered = false
      var answeredOnMain = false

      let asked = Date()
      world.ask(method) { result in
        answer = result
        answered = true
        answeredOnMain = Thread.isMainThread
      }

      XCTAssertLessThan(
        Date().timeIntervalSince(asked), 0.5,
        "\(method) held the main thread until the system answered")
      XCTAssertFalse(answered, "\(method) answered before the system did")
      system.statusGate?.signal()
      world.waitUntil(method) { answered }
      XCTAssertTrue(answeredOnMain, "\(method) answered off the main thread")
      XCTAssertEqual(answer as? String, "enabled")
    }
  }

  /// Questions asked back to back are answered in the order they were asked,
  /// and a later one sees what an earlier one did: the status asked after a
  /// registration is the status after it, however long the system took.
  func testRegistrationQuestionsAreAnsweredInTheOrderAsked() {
    let world = World()
    world.helper.status = .notRegistered
    world.helper.statusAfterRegister = .enabled
    world.helper.registerDelay = 0.2
    var answers: [String] = []

    world.ask("registerHelper") { answers.append("register \($0 as? String ?? "?")") }
    world.ask("helperStatus") { answers.append("status \($0 as? String ?? "?")") }
    world.waitUntil("both") { answers.count == 2 }

    XCTAssertEqual(answers, ["register enabled", "status enabled"])
  }

  func testItRegistersTheHelperAndReportsWhatCameOfIt() {
    let world = World()
    world.helper.status = .notRegistered
    world.helper.statusAfterRegister = .requiresApproval

    let result = world.call("registerHelper")

    XCTAssertEqual(world.helper.registrations, 1)
    XCTAssertEqual(result as? String, "requires_approval")
  }

  /// An application that is not the one the owner installed installs nothing.
  ///
  /// `xcodebuild test` raises the real app as its test host, with the real
  /// environment, and it behaves like the real thing: it connects to the live
  /// socket, learns the helper's version through `hello`, and runs a full
  /// registration cycle when the two differ. On 2026-09-09 that cost the owner
  /// twelve minutes of unwatched machine.
  ///
  /// Pointing the test host at another home moves the socket and the data
  /// directory, and covers everything that is read. It cannot cover this:
  /// `SMAppService` is bound to the user session and follows no path at all. So
  /// the refusal is its own, and it answers the same question the helper has
  /// asked about its own copies since that morning.
  func testAnAppOutsideTheAccountsHomeInstallsNothing() throws {
    let world = World()
    world.servesTheAccountsOwnInstallation = false
    world.helper.status = .notRegistered

    let register = try XCTUnwrap(world.call("registerHelper") as? FlutterError)
    let unregister = try XCTUnwrap(world.call("unregisterHelper") as? FlutterError)
    let login = try XCTUnwrap(
      world.call("setMainAppLoginEnabled", ["enabled": true]) as? FlutterError)

    XCTAssertEqual(register.code, "not_this_installation")
    XCTAssertEqual(unregister.code, "not_this_installation")
    XCTAssertEqual(login.code, "not_this_installation")
    XCTAssertEqual(world.helper.registrations, 0, "it registered anyway")
    XCTAssertEqual(world.helper.unregistrations, 0, "it unregistered anyway")
    XCTAssertEqual(world.mainApp.registrations, 0, "it took the login item anyway")
  }

  /// The ordinary machine is unaffected: the app the owner installed installs.
  func testTheAccountsOwnAppStillRegisters() {
    let world = World()
    world.helper.status = .notRegistered
    world.helper.statusAfterRegister = .enabled

    XCTAssertEqual(world.call("registerHelper") as? String, "enabled")
    XCTAssertEqual(world.helper.registrations, 1)
  }

  /// «Unregister helper» is remembered: the status says «withdrawn» over the
  /// window's next starts, where `SMAppService` says only «not registered»,
  /// and the window leaves the helper off (task 430).
  func testTakingTheHelperOffIsRememberedUntilItIsRegistered() {
    let world = World()
    world.helper.status = .enabled
    world.helper.statusAfterUnregister = .notRegistered
    world.helper.statusAfterRegister = .enabled

    XCTAssertEqual(world.call("withdrawHelper") as? String, "withdrawn")
    XCTAssertTrue(world.helperWithdrawn)
    XCTAssertEqual(world.call("helperStatus") as? String, "withdrawn")
    // A build without the helper over it keeps the mark (design, finding 4).
    world.helper.status = .notFound
    XCTAssertEqual(world.call("helperStatus") as? String, "withdrawn")
    world.helper.status = .notRegistered

    XCTAssertEqual(world.call("registerHelper") as? String, "enabled")
    XCTAssertFalse(world.helperWithdrawn, "a registration ends it")
    XCTAssertEqual(world.call("helperStatus") as? String, "enabled")
  }

  /// The cycle's first step and the removal unregister without keeping the
  /// helper off; Login Items turning it on ends the mark as well.
  func testOnlyTheOwnersTakingOffKeepsTheHelperOff() {
    let world = World()
    world.helper.status = .notRegistered
    world.helperWithdrawn = true
    XCTAssertEqual(world.call("unregisterHelper") as? String, "not_registered")
    XCTAssertFalse(world.helperWithdrawn)
    XCTAssertEqual(world.call("helperStatus") as? String, "not_registered")

    world.helperWithdrawn = true
    world.helper.status = .enabled
    XCTAssertEqual(world.call("helperStatus") as? String, "enabled")
    XCTAssertFalse(world.helperWithdrawn, "enabled in Login Items ends it")
  }

  /// A refusal to take it off remembers nothing.
  func testATakingOffThatFailedIsNotRemembered() throws {
    let world = World()
    world.helper.status = .enabled
    world.helper.unregisterFailure = NSError(domain: "test", code: 1)
    let error = try XCTUnwrap(world.call("withdrawHelper") as? FlutterError)
    XCTAssertEqual(error.code, "unregistration_failed")
    XCTAssertFalse(world.helperWithdrawn)
  }

  func testItUnregistersTheHelperAndReportsWhatCameOfIt() {
    let world = World()
    world.helper.status = .enabled
    world.helper.statusAfterUnregister = .notRegistered

    let result = world.call("unregisterHelper")

    XCTAssertEqual(world.helper.unregistrations, 1)
    XCTAssertEqual(result as? String, "not_registered")
  }

  /// A first install, and the one case the registration cycle cannot survive.
  ///
  /// `SMAppService.unregister()` throws when there is nothing registered to
  /// remove — measured on macOS 26: `SMAppServiceErrorDomain` code 1,
  /// «Operation not permitted». The cycle unregisters before it registers, on
  /// purpose, so a throw here used to end it before the registration was ever
  /// issued: the person who had just opened saqlume for the first time was told
  /// that it could not unregister a helper he had never had, and no helper was
  /// installed.
  ///
  /// What «could not unregister» means is that it is still registered. When
  /// nothing is, the caller has what it asked for, whatever the system thought
  /// of being asked.
  func testNothingToUnregisterIsNotAFailureToUnregister() {
    let cases: [(SMAppService.Status, String)] = [
      (.notRegistered, "not_registered"),
      (.notFound, "not_found"),
    ]

    for (status, wireName) in cases {
      let world = World()
      world.helper.status = status
      world.helper.unregisterFailure = NSError(
        domain: "SMAppServiceErrorDomain", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])

      let result = world.call("unregisterHelper")

      XCTAssertEqual(
        result as? String, wireName,
        "a service that is not registered is the outcome the caller wanted")
    }
  }

  /// The refusal that is a refusal: the job is still there afterwards, so the
  /// next registration would find the record this cycle exists to clear.
  func testAnUnregistrationThatLeftTheHelperRegisteredIsReported() throws {
    let world = World()
    world.helper.status = .enabled
    world.helper.unregisterFailure = NSError(
      domain: "SMAppServiceErrorDomain", code: 1,
      userInfo: [NSLocalizedDescriptionKey: "/private/var/db/secret-path denied for uid 501"])

    let error = try XCTUnwrap(world.call("unregisterHelper") as? FlutterError)

    XCTAssertEqual(error.code, "unregistration_failed")
    let message = try XCTUnwrap(error.message)
    XCTAssertFalse(message.contains("secret-path"))
    XCTAssertFalse(message.contains("uid 501"))
  }

  func testARefusedRegistrationIsReportedWithoutRepeatingWhatTheSystemSaid() throws {
    let world = World()
    world.helper.registerFailure = NSError(
      domain: "SMAppServiceErrorDomain", code: 1,
      userInfo: [NSLocalizedDescriptionKey: "/private/var/db/secret-path denied for uid 501"])

    let error = try XCTUnwrap(world.call("registerHelper") as? FlutterError)

    XCTAssertEqual(error.code, "registration_failed")
    let message = try XCTUnwrap(error.message)
    XCTAssertFalse(message.isEmpty)
    XCTAssertFalse(message.contains("secret-path"))
    XCTAssertFalse(message.contains("uid 501"))
  }

  func testTheLoginItemQuestionsGoToTheAppAndNotToTheHelper() {
    let world = World()
    world.helper.status = .notRegistered
    world.mainApp.status = .enabled

    XCTAssertEqual(world.call("mainAppLoginStatus") as? String, "enabled")
    XCTAssertEqual(world.helper.registrations, 0)
  }

  func testTurningTheLoginItemOnRegistersTheAppItself() {
    let world = World()
    world.mainApp.statusAfterRegister = .enabled

    let result = world.call("setMainAppLoginEnabled", ["enabled": true])

    XCTAssertEqual(world.mainApp.registrations, 1)
    XCTAssertEqual(world.mainApp.unregistrations, 0)
    XCTAssertEqual(result as? String, "enabled")
  }

  func testTurningTheLoginItemOffUnregistersTheAppItself() {
    let world = World()
    world.mainApp.statusAfterUnregister = .notRegistered

    let result = world.call("setMainAppLoginEnabled", ["enabled": false])

    XCTAssertEqual(world.mainApp.unregistrations, 1)
    XCTAssertEqual(world.mainApp.registrations, 0)
    XCTAssertEqual(result as? String, "not_registered")
  }

  /// The journal the owner sends names what the system refused: the app and
  /// the helper go through the same service (the review of task 511).
  func testARefusalNamesTheAppOrTheHelper() {
    let world = World()
    let refused = NSError(domain: "test", code: 1)
    for service in [world.mainApp, world.helper] {
      service.status = .enabled
      service.registerFailure = refused
      service.unregisterFailure = refused
    }
    XCTAssertEqual(
      toldToTheWindow {
        _ = world.call("setMainAppLoginEnabled", ["enabled": true])
        _ = world.call("setMainAppLoginEnabled", ["enabled": false])
        _ = world.call("registerHelper")
        _ = world.call("unregisterHelper")
      },
      [
        "The app could not be set to open at login.",
        "The app could not be set not to open at login.",
        "The helper could not be registered.",
        "The helper could not be unregistered.",
      ])
  }

  func testItOpensTheLoginItemsPaneWhenAsked() {
    let world = World()

    _ = world.call("showLoginItemsSettings")

    XCTAssertEqual(world.loginItemsSettingsOpenings, 1)
  }

  func testItSaysWhetherItMayRecordTheScreen() {
    let world = World()

    world.recordingAllowed = false
    XCTAssertEqual(world.call("screenRecordingAllowed") as? Bool, false)
    world.recordingAllowed = true
    XCTAssertEqual(world.call("screenRecordingAllowed") as? Bool, true)
    XCTAssertEqual(world.screenRecordingRequests, 0)
  }

  /// Asked once by the window as it starts; the host tells it every change
  /// after that.
  func testItSaysWhetherTheWindowIsInSight() {
    let world = World()

    XCTAssertEqual(world.call("windowInSight") as? Bool, true)
    world.windowInSight = false
    XCTAssertEqual(world.call("windowInSight") as? Bool, false)
  }

  /// «Show in Finder» of a file's menu: the Finder told to select it, which
  /// brings the Finder to the front. `open -R` run by the window answered 0
  /// and left the Finder behind it (the owner, 2026-12-13: «меню есть, жму
  /// «Показать в Finder» — ничего»). A relative path is no call; a path that
  /// names nothing says no and selects nothing.
  func testItSelectsAFileInTheFinder() throws {
    let room = FileManager.default.temporaryDirectory
      .appendingPathComponent("saqlume-select-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: room) }
    let file = room.appendingPathComponent("diagram.html")
    FileManager.default.createFile(atPath: file.path, contents: Data("<p>".utf8))
    let world = World()

    XCTAssertEqual(world.call("selectInFinder", ["path": file.path]) as? Bool, true)
    XCTAssertEqual(world.selectedInFinder, [file])

    XCTAssertEqual(
      world.call("selectInFinder", ["path": room.appendingPathComponent("gone.html").path])
        as? Bool,
      false)
    let relative = try XCTUnwrap(
      world.call("selectInFinder", ["path": "docs/diagram.html"]) as? FlutterError)
    XCTAssertEqual(relative.code, "bad_arguments")
    XCTAssertEqual(world.selectedInFinder, [file])
  }

  func testItAsksForScreenRecordingWhenTold() {
    let world = World()

    XCTAssertNil(world.call("askForScreenRecording"))

    XCTAssertEqual(world.screenRecordingRequests, 1)
  }

  /// Which theme to be in is the helper's to say, and it says so only once a
  /// connection exists. The host remembers what the panel settled on, and this
  /// route is how the dashboard's engine reads the same memory before its first
  /// frame — so the two windows cannot come up disagreeing.
  func testTheThemeTheOwnerWasLastInIsAnsweredToTheDashboard() {
    let world = World()
    world.rememberedTheme = "dark"

    XCTAssertEqual(world.call("rememberedTheme") as? String, "dark")
  }

  /// A first launch has nothing to remember, and that is an answer rather than a
  /// guess: the window then stands in the machine's theme.
  func testNothingRememberedIsAnsweredAsNothing() {
    let world = World()

    XCTAssertNil(world.call("rememberedTheme"))
  }

  /// The window asks whether it runs in the test host before it starts any
  /// program of the owner's: the host is this same app on his machine, and
  /// under `xcodebuild test` it must not ask `claude agents` for his
  /// conversations. The answer is the one the layout is kept by.
  func testTheWindowIsToldWhenItRunsInTheTestHost() {
    let world = World()
    let underTests = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]

    XCTAssertEqual(world.call("runsUnderTests") as? Bool, true, "this case runs in the test host")
    XCTAssertFalse(AppWindow.runsUnderTests([:]))
    XCTAssertTrue(AppWindow.runsUnderTests(underTests))
  }

  func testItRefusesToTrashTheDataWhileTheHelperIsStillOnTheSocket() throws {
    let world = World()
    world.helperSocketExists = true

    let error = try XCTUnwrap(world.call("trashLocalData") as? FlutterError)

    XCTAssertEqual(error.code, "helper_still_running")
    XCTAssertEqual(world.trashed, [])
  }

  func testItTrashesItsOwnDirectoryAndNoOtherOnceTheSocketIsGone() {
    let world = World()
    world.helperSocketExists = false
    world.helperWithdrawn = true

    let result = world.call("trashLocalData")

    XCTAssertEqual(world.trashed, [world.dataDirectory])
    XCTAssertNil(result)
    XCTAssertFalse(world.helperWithdrawn, "the mark goes with the data (task 430)")
  }

  /// The journal of what went wrong goes with the data, after them; one
  /// never written leaves nothing to move.
  func testTheLogFolderGoesToTheTrashAfterTheData() throws {
    let logs = FileManager.default.temporaryDirectory
      .appendingPathComponent("saqlume-logs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: logs) }
    let world = World()
    world.helperSocketExists = false
    world.logDirectory = logs

    XCTAssertNil(world.call("trashLocalData"))
    XCTAssertEqual(world.trashed, [world.dataDirectory, logs])

    let unwritten = World()
    unwritten.helperSocketExists = false
    unwritten.logDirectory = logs.appendingPathComponent("never", isDirectory: true)
    XCTAssertNil(unwritten.call("trashLocalData"))
    XCTAssertEqual(unwritten.trashed, [unwritten.dataDirectory])
  }

  /// The caches go with the data, after the journal (task 640).
  func testTheCachesGoToTheTrashWithTheData() throws {
    let (world, logs, helper, window) = try worldWithFolders()

    XCTAssertNil(world.call("trashLocalData"))
    XCTAssertEqual(world.trashed, [world.dataDirectory, logs, helper, window])
  }

  /// One that would not go stops nothing, and the window hears which.
  func testACacheThatStaysIsNamedAndStopsNothing() throws {
    let (world, logs, helper, window) = try worldWithFolders()
    world.trashRefuses = [helper.lastPathComponent]

    let said = try XCTUnwrap(world.call("trashLocalData") as? [String: [String]])

    XCTAssertEqual(said, ["stayed": [helper.path]])
    XCTAssertEqual(world.trashed, [world.dataDirectory, logs, window])
    XCTAssertEqual(world.windowForgotten, 1, "the data went")
  }

  func testDataThatStaysKeepsTheCachesToo() throws {
    let (world, _, _, _) = try worldWithFolders()
    world.trashRefuses = [world.dataDirectory.lastPathComponent]

    XCTAssertEqual((world.call("trashLocalData") as? FlutterError)?.code, "trash_failed")
    XCTAssertEqual(world.trashed, [])
  }

  /// What the removal's window says before anything goes: the app's place and
  /// the folders there are.
  func testARemovalIsDescribedBeforeItBegins() throws {
    let (world, logs, helper, window) = try worldWithFolders()

    let said = try XCTUnwrap(world.call("describeRemoval") as? [String: Any])

    XCTAssertEqual(said["app"] as? String, "/Applications/saqlume.app")
    XCTAssertEqual(
      said["folders"] as? [String], [world.dataDirectory, logs, helper, window].map(\.path))
    XCTAssertEqual(world.trashed, [])

    try FileManager.default.removeItem(at: helper)
    let less = try XCTUnwrap(world.call("describeRemoval") as? [String: Any])
    XCTAssertEqual(less["folders"] as? [String], [world.dataDirectory, logs, window].map(\.path))

    // From a disk image the app cannot go, and none is promised.
    world.runsFromReadOnlyVolume = true
    let fromImage = try XCTUnwrap(world.call("describeRemoval") as? [String: Any])
    XCTAssertNil(fromImage["app"])
  }

  func testTheAppGoesToTheTrash() {
    let world = World()
    XCTAssertNil(world.call("trashApp"))
    XCTAssertEqual(world.trashed, [world.appBundle])
  }

  func testTheAppStaysWhereItCannotOrMustNotGo() {
    let running = World()
    running.helperSocketExists = true
    XCTAssertEqual((running.call("trashApp") as? FlutterError)?.code, "helper_still_running")

    let image = World()
    image.runsFromReadOnlyVolume = true
    XCTAssertEqual((image.call("trashApp") as? FlutterError)?.code, "app_cannot_move")

    let another = World()
    another.servesTheAccountsOwnInstallation = false
    XCTAssertEqual((another.call("trashApp") as? FlutterError)?.code, "not_this_installation")

    let refused = World()
    refused.trashFailure = NSError(domain: NSCocoaErrorDomain, code: 513)
    XCTAssertEqual((refused.call("trashApp") as? FlutterError)?.code, "trash_failed")

    XCTAssertEqual([running, image, another, refused].flatMap(\.trashed), [])
  }

  /// The quit says whether the owner has answered already.
  func testTheQuitCarriesWhetherItWasAsked() {
    let world = World()
    XCTAssertNil(world.call("quit"))
    XCTAssertNil(world.call("quit", ["asked": true]))
    world.waitUntil("the quit") { world.quits.count == 2 }
    XCTAssertEqual(world.quits, [false, true])
  }

  /// The world with a journal and both caches on the disk, in that order.
  private func worldWithFolders() throws -> (World, URL, URL, URL) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("saqlume-removal-\(UUID().uuidString)", isDirectory: true)
    let folders = ["logs", "cache.helper", "cache"].map {
      root.appendingPathComponent($0, isDirectory: true)
    }
    for folder in folders {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let world = World()
    world.logDirectory = folders[0]
    world.cacheDirectories = [folders[1], folders[2]]
    return (world, folders[0], folders[1], folders[2])
  }

  func testAFailedTrashIsReportedRatherThanPassedOffAsDone() throws {
    let world = World()
    world.helperSocketExists = false
    world.trashFailure = NSError(
      domain: NSCocoaErrorDomain, code: 513,
      userInfo: [NSLocalizedDescriptionKey: "/Users/someone/Library denied"])

    let error = try XCTUnwrap(world.call("trashLocalData") as? FlutterError)

    XCTAssertEqual(error.code, "trash_failed")
    XCTAssertFalse(try XCTUnwrap(error.message).contains("/Users/someone"))
  }

  /// Publishing the hook bridge belongs to the helper, which is the single
  /// writer the atomic publish protocol assumes. The channel not answering to
  /// it is the rule, not an omission.
  func testTheChannelCannotWriteIntoApplicationSupport() {
    let world = World()

    let result = world.call("installBundledHookBridge", ["vendor": "codex"])

    XCTAssertTrue(result is NSObject)
    XCTAssertEqual(result as? NSObject, FlutterMethodNotImplemented)
    XCTAssertEqual(world.trashed, [])
  }

  func testACallWithoutTheArgumentItNeedsIsRefused() throws {
    let world = World()

    let missingFlag = try XCTUnwrap(world.call("setMainAppLoginEnabled") as? FlutterError)

    XCTAssertEqual(missingFlag.code, "bad_arguments")
    XCTAssertEqual(world.mainApp.registrations, 0)
    XCTAssertEqual(world.mainApp.unregistrations, 0)
  }

  /// A banner is the one thing the channel shows the owner on its own: an agent
  /// stopped and is waiting for him. The words come from the panel, which knows
  /// his language; the identifier names the episode, so asking twice replaces
  /// rather than stacks.
  func testABannerIsPostedWithTheWordsAndTheEpisodeItWasAskedFor() {
    let world = World()

    let result = world.call(
      "postNotification",
      ["id": "session-1@2026-08-24T08:30:00Z", "title": "kj", "body": "waits for you"])

    XCTAssertNil(result)
    XCTAssertEqual(world.posted.count, 1)
    XCTAssertEqual(world.posted.first?.id, "session-1@2026-08-24T08:30:00Z")
    XCTAssertEqual(world.posted.first?.title, "kj")
    XCTAssertEqual(world.posted.first?.body, "waits for you")
  }

  /// The banner carries the session's terminal when the panel knows it, so a
  /// click on it goes to the window. A name of the wrong shape costs the
  /// click-through and not the banner: the owner still has to hear that his
  /// agent is waiting, and the name is dropped before it can reach a command
  /// line.
  func testABannerCarriesTheTerminalItCanUseAndDropsTheOneItCannot() {
    let world = World()

    _ = world.call(
      "postNotification",
      ["id": "session-1@since", "title": "kj", "body": "waits for you", "tty": "ttys041"])
    _ = world.call(
      "postNotification",
      ["id": "session-2@since", "title": "arch", "body": "waits for you"])
    let result = world.call(
      "postNotification",
      ["id": "session-3@since", "title": "x", "body": "y", "tty": "ttys041; rm -rf /"])
    let unexpected = world.call(
      "postNotification",
      ["id": "session-4@since", "title": "y", "body": "z", "tty": "console"])

    XCTAssertNil(result)
    XCTAssertNil(unexpected)
    XCTAssertEqual(world.posted.map(\.tty), ["ttys041", nil, nil, nil])
    XCTAssertEqual(world.posted.count, 4)
  }

  /// A background job no terminal shows rides with its banner too, so a click
  /// opens it in the console. A name the console would not take is dropped,
  /// and the banner still goes up.
  func testABannerCarriesTheJobItCanUseAndDropsTheOneItCannot() {
    let world = World()

    _ = world.call(
      "postNotification",
      ["id": "session-1@since", "title": "kj", "body": "waits for you", "job": "19826431"])
    let result = world.call(
      "postNotification",
      ["id": "session-2@since", "title": "x", "body": "y", "job": "1982643; rm -rf /"])
    _ = world.call(
      "postNotification",
      ["id": "session-3@since", "title": "y", "body": "z", "job": "1982643A"])

    XCTAssertNil(result)
    XCTAssertEqual(world.posted.map(\.job), ["19826431", nil, nil])
  }

  /// A codex thread no window shows has its row ride with the banner, so a
  /// click does what a press on the row does. A name of another shape is
  /// dropped, and the banner still goes up.
  func testABannerCarriesTheRowItCanUseAndDropsTheOneItCannot() {
    let world = World()

    _ = world.call(
      "postNotification",
      [
        "id": "a@since", "title": "timer", "body": "waits for you",
        "session": "process-codex-502-0-1792676914243396",
      ])
    _ = world.call(
      "postNotification",
      ["id": "b@since", "title": "x", "body": "y", "session": "process; rm -rf /"])

    XCTAssertEqual(
      world.posted.map(\.session), ["process-codex-502-0-1792676914243396", nil])
  }

  /// A banner about the hooks has no session to go to: it names the place in
  /// the window where its row's press goes — the settings, at the hooks. A
  /// name of another shape is dropped, and the banner still goes up.
  func testABannerCarriesThePlaceItCanUseAndDropsTheOneItCannot() {
    let world = World()

    _ = world.call(
      "postNotification",
      [
        "id": "hooks-need-repair", "title": "Codex", "body": "repair",
        "section": "settings", "anchor": "hooks",
      ])
    _ = world.call(
      "postNotification",
      ["id": "b", "title": "x", "body": "y", "section": "settings; rm", "anchor": "a b"])

    XCTAssertEqual(world.posted.map(\.section), ["settings", nil])
    XCTAssertEqual(world.posted.map(\.anchor), ["hooks", nil])
  }

  /// A banner the owner can answer on the spot carries its buttons (task
  /// 152); one of another shape is dropped, and the banner still goes up.
  func testABannerCarriesItsButtonsAndDropsTheOneItCannotUse() throws {
    let world = World()

    _ = world.call(
      "postNotification",
      [
        "id": "a", "title": "x", "body": "y",
        "buttons": [
          ["id": "lower", "title": "Lower the priority"], ["id": "pause", "title": "Pause"],
          ["id": "rm -rf /", "title": "z"], ["id": "bare"], ["id": "empty", "title": ""],
        ],
      ])
    _ = world.call("postNotification", ["id": "b", "title": "x", "body": "y"])

    XCTAssertEqual(world.posted.map(\.buttons.count), [2, 0])
    let category = try XCTUnwrap(OwnerNotificationCenter.category(of: world.posted[0].buttons))
    XCTAssertEqual(category.actions.map(\.identifier), ["lower", "pause"])
    XCTAssertEqual(category.actions.map(\.title), ["Lower the priority", "Pause"])
    // An answer leaves the owner where they are.
    XCTAssertEqual(category.actions.map(\.options), [[], []])
    XCTAssertNil(OwnerNotificationCenter.category(of: world.posted[1].buttons))
  }

  /// A press on a button and one on the banner itself are told apart by the
  /// action the centre names.
  func testAPressOnABannersButtonIsNotAPressOnTheBanner() {
    XCTAssertEqual(OwnerNotificationCenter.button(of: "pause"), "pause")
    XCTAssertNil(OwnerNotificationCenter.button(of: UNNotificationDefaultActionIdentifier))
    XCTAssertNil(OwnerNotificationCenter.button(of: UNNotificationDismissActionIdentifier))
  }

  /// A banner outlives its reason unless it is taken back: the episode it
  /// announced ended, or the owner saw it by walking into the window.
  func testABannerIsWithdrawnByItsEpisode() throws {
    let world = World()

    XCTAssertNil(world.call("withdrawNotification", ["id": "session-1@since"]))
    let error = try XCTUnwrap(world.call("withdrawNotification") as? FlutterError)

    XCTAssertEqual(world.withdrawn, ["session-1@since"])
    XCTAssertEqual(error.code, "bad_arguments")
  }

  /// The centre keeps banners across launches, and a window that does not
  /// know what an earlier one said cannot take it back: it asks first. The
  /// answer comes on the main queue, whatever queue the centre used.
  func testTheBannersTheCentreStillHoldsAreAnsweredByTheirIds() {
    let world = World()
    world.delivered = ["session-1@2026-11-13T01:16:40.000Z", "hooks-need-repair"]

    XCTAssertEqual(
      world.call("deliveredNotifications") as? [String],
      ["session-1@2026-11-13T01:16:40.000Z", "hooks-need-repair"])
  }

  /// The watcher may have spoken before the dashboard's engine was listening,
  /// so the engine asks once, and gets what the watcher has: a name or nothing.
  func testTheOwnersTerminalIsAnsweredAsTheWatcherHasIt() {
    let world = World()

    XCTAssertNil(world.call("ownerTerminal"))
    world.ownerTerminal = "ttys041"
    XCTAssertEqual(world.call("ownerTerminal") as? String, "ttys041")
  }

  func testABannerWithoutItsWordsIsRefused() throws {
    let world = World()

    let error = try XCTUnwrap(
      world.call("postNotification", ["id": "session-1"]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.posted.count, 0)
  }

  /// One click to the session's window. The channel checks the shape of what it
  /// is handed and hands the rest to whoever knows the terminal; what comes back
  /// is a word, and the panel decides what to do with it.
  func testActivatingATerminalIsAskedByItsTtyAndAnsweredWithAnOutcome() {
    let world = World()
    world.terminalOutcome = .activated

    let result = world.call("activateTerminal", ["tty": "ttys041"])

    XCTAssertEqual(world.activatedTtys, ["ttys041"])
    XCTAssertEqual(result as? String, "activated")
  }

  func testATtyOfTheWrongShapeIsRefusedBeforeAnythingRuns() throws {
    let world = World()

    for bad in ["", "ttys41", "ttys0411", "/dev/ttys041", "ttys04a", "ttys041; rm -rf /"] {
      let error = try XCTUnwrap(world.call("activateTerminal", ["tty": bad]) as? FlutterError, bad)
      XCTAssertEqual(error.code, "bad_arguments", bad)
    }
    XCTAssertEqual(world.activatedTtys, [])
  }

  /// The window says which theme it settled on; the host writes it down for
  /// the next launch. A word this build has no theme for is refused rather
  /// than written, or the next launch would open in a guess.
  func testTheThemeTheWindowSettledOnIsWrittenDown() throws {
    let world = World()

    XCTAssertNil(world.call("rememberTheme", ["theme": "dark"]))
    let error = try XCTUnwrap(world.call("rememberTheme", ["theme": "sepia"]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.rememberedThemes, ["dark"])
  }

  /// The layout is the window's own text: kept as it came and handed back as
  /// it was kept. The host does not read it.
  func testTheLayoutIsHandedBackAsItWasKept() throws {
    let world = World()
    world.storedLayout = "{\"left\":[\"sleep\"]}"

    XCTAssertEqual(world.call("windowLayout") as? String, "{\"left\":[\"sleep\"]}")
    XCTAssertNil(world.call("rememberWindowLayout", ["layout": "{}"]))
    let error = try XCTUnwrap(world.call("rememberWindowLayout", [:]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.writtenLayouts, ["{}"])
  }

  /// The launches are the window's own text as well: kept as they came and
  /// handed back as they were kept.
  func testTheLaunchMemoryIsHandedBackAsItWasKept() throws {
    let world = World()
    world.storedLaunchMemory = "{\"seeded\":true}"

    XCTAssertEqual(world.call("launchMemory") as? String, "{\"seeded\":true}")
    XCTAssertNil(world.call("rememberLaunchMemory", ["memory": "{}"]))
    let error = try XCTUnwrap(
      world.call("rememberLaunchMemory", ["memory": 5]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.writtenLaunchMemories, ["{}"])
  }

  /// How the bottom terminals were left is the window's own text as well.
  func testTheBottomTerminalsAreHandedBackAsTheyWereKept() throws {
    let world = World()
    world.storedBottomTerminals = "{\"jobs\":{}}"

    XCTAssertEqual(world.call("bottomTerminals") as? String, "{\"jobs\":{}}")
    XCTAssertNil(world.call("rememberBottomTerminals", ["memory": "{}"]))
    let error = try XCTUnwrap(
      world.call("rememberBottomTerminals", ["memory": 5]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.writtenBottomTerminals, ["{}"])
  }

  /// The panel answers when the owner closes it, not when it is asked for.
  /// The fake closes it a turn of the run loop later.
  func testAFolderIsChosenAndAnsweredWhenThePanelCloses() throws {
    let world = World()
    world.chosenFolder = "/Users/owner/p"

    XCTAssertEqual(world.call("chooseFolder", ["hidden": false]) as? String, "/Users/owner/p")
    world.chosenFolder = nil
    XCTAssertNil(
      world.call("chooseFolder", ["hidden": true, "startingAt": "/Users/owner/d"] as [String: Any]))
    // Where it opens is a convenience: of another shape, it is dropped.
    XCTAssertNil(world.call("chooseFolder", ["hidden": false, "startingAt": 7] as [String: Any]))
    let error = try XCTUnwrap(world.call("chooseFolder", ["hidden": "yes"]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.folderQuestions, [false, true, false])
    XCTAssertEqual(world.folderStarts, [nil, "/Users/owner/d", nil])
  }

  /// A periodic task's command (task 84): the panel opens in the project's
  /// folder and answers with the file; without the folder it is not opened.
  func testACommandFileIsChosenWhereTheProjectIs() throws {
    let world = World()
    world.chosenCommandFile = "/Users/owner/p/tool/check.sh"

    XCTAssertEqual(
      world.call("chooseCommandFile", ["startingAt": "/Users/owner/p"]) as? String,
      "/Users/owner/p/tool/check.sh")
    world.chosenCommandFile = nil
    XCTAssertNil(world.call("chooseCommandFile", ["startingAt": "/Users/owner/p"]))
    let missing = try XCTUnwrap(world.call("chooseCommandFile", [String: Any]()) as? FlutterError)

    XCTAssertEqual(missing.code, "bad_arguments")
    XCTAssertEqual(world.commandFileStarts, ["/Users/owner/p", "/Users/owner/p"])
  }

  /// Rule 13 of `2026-10-17-new-session-dialog-plan.md`: the window says
  /// the recent folders after every change, and a list the menu cannot read
  /// whole is refused and leaves the menu as it was.
  func testTheRecentFoldersReachTheMenuWholeOrNotAtAll() throws {
    let world = World()

    XCTAssertNil(
      world.call(
        "setRecentFolders",
        ["folders": [["path": "/Users/owner/d/tez", "title": "tez"]]]))
    XCTAssertNil(world.call("setRecentFolders", ["folders": [] as [Any]]))
    let missing = try XCTUnwrap(world.call("setRecentFolders", [String: Any]()) as? FlutterError)
    let broken = try XCTUnwrap(
      world.call(
        "setRecentFolders",
        ["folders": [["path": "/Users/owner/d/tez", "title": "tez"], ["path": "/x"]]])
        as? FlutterError)

    XCTAssertEqual(missing.code, "bad_arguments")
    XCTAssertEqual(broken.code, "bad_arguments")
    XCTAssertEqual(
      world.recentFolders.map { folders in folders.map { $0.path } }, [["/Users/owner/d/tez"], []])
    XCTAssertEqual(world.recentFolders.first?.map { $0.title }, ["tez"])
  }

  /// A console's viewer runs under a pid Dart started it under, and its tty
  /// is the kernel's to say. Only a name of the shape every route takes comes
  /// back, and only a pid that can be one is asked about.
  func testTheTerminalOfAViewerIsNamedByItsPid() throws {
    let world = World()
    world.terminalsByPid = [4242: "ttys041", 4343: "console"]

    XCTAssertEqual(world.call("terminalOf", ["pid": 4242]) as? String, "ttys041")
    XCTAssertNil(world.call("terminalOf", ["pid": 4343]), "a name of another shape is no tty")
    XCTAssertNil(world.call("terminalOf", ["pid": 4444]), "a process with no terminal")
    for bad in ["4242", 0, -1, Int(Int32.max) + 1] as [Any] {
      let error = try XCTUnwrap(
        world.call("terminalOf", ["pid": bad]) as? FlutterError, "\(bad)")
      XCTAssertEqual(error.code, "bad_arguments", "\(bad)")
    }
    XCTAssertEqual(world.askedPids, [4242, 4343, 4444])
  }

  /// A bottom terminal's shell is asked about by the pid Dart started it
  /// under: its programs by name, nothing for a pid that is not the app's.
  func testTheProgramsOfAShellAreNamedByItsPid() throws {
    let world = World()
    world.childrenByPid = [4242: ["make"], 4343: []]

    XCTAssertEqual(world.call("shellChildren", ["pid": 4242]) as? [String], ["make"])
    XCTAssertEqual(world.call("shellChildren", ["pid": 4343]) as? [String], [])
    XCTAssertNil(world.call("shellChildren", ["pid": 4444]), "not a shell of the app's")
    for bad in ["4242", 0, -1, Int(Int32.max) + 1] as [Any] {
      let error = try XCTUnwrap(
        world.call("shellChildren", ["pid": bad]) as? FlutterError, "\(bad)")
      XCTAssertEqual(error.code, "bad_arguments", "\(bad)")
    }
    XCTAssertEqual(world.askedShells, [4242, 4343, 4444])
  }

  /// A terminal's shell is asked where it stands by the pid Dart started it
  /// under: its folder, nothing for a pid that is not the app's.
  func testTheFolderOfAShellIsAskedByItsPid() throws {
    let world = World()
    world.foldersByPid = [4242: "/Users/owner/d/saqlume"]

    XCTAssertEqual(world.call("shellFolder", ["pid": 4242]) as? String, "/Users/owner/d/saqlume")
    XCTAssertNil(world.call("shellFolder", ["pid": 4444]), "not a shell of the app's")
    for bad in ["4242", 0, -1, Int(Int32.max) + 1] as [Any] {
      let error = try XCTUnwrap(
        world.call("shellFolder", ["pid": bad]) as? FlutterError, "\(bad)")
      XCTAssertEqual(error.code, "bad_arguments", "\(bad)")
    }
    XCTAssertEqual(world.askedFolders, [4242, 4444])
  }

  /// A console's viewer is asked about by the pid Dart started it under: its
  /// first argument, nothing for a pid that is not the app's.
  func testTheFirstWordOfAViewerIsNamedByItsPid() throws {
    let world = World()
    world.viewerWordsByPid = [4242: "attach", 4343: "agents"]

    XCTAssertEqual(world.call("viewerWord", ["pid": 4242]) as? String, "attach")
    XCTAssertEqual(world.call("viewerWord", ["pid": 4343]) as? String, "agents")
    XCTAssertNil(world.call("viewerWord", ["pid": 4444]), "not a viewer of the app's")
    for bad in ["4242", 0, -1, Int(Int32.max) + 1] as [Any] {
      let error = try XCTUnwrap(
        world.call("viewerWord", ["pid": bad]) as? FlutterError, "\(bad)")
      XCTAssertEqual(error.code, "bad_arguments", "\(bad)")
    }
    XCTAssertEqual(world.askedViewers, [4242, 4343, 4444])
  }

  /// The route's own answer, from the kernel, for a child sitting in a
  /// pseudo-terminal of its own as a console's viewer does: the shell says
  /// its pid and its tty, then turns into a sleep under the same pid.
  func testTheTerminalOfAChildIsWhatTheChildItselfSaysItIs() throws {
    let world = World()
    world.asksTheKernel = true
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/script")
    child.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "echo $$ $(tty); exec sleep 30"]
    let input = Pipe()
    let output = Pipe()
    child.standardInput = input
    child.standardOutput = output
    child.standardError = FileHandle.nullDevice
    try child.run()
    defer {
      child.terminate()
      child.waitUntilExit()
    }

    let said = firstLine(of: output.fileHandleForReading).split(separator: " ")
    let pid = try XCTUnwrap(Int(said.first ?? ""), "the child said no pid")
    let tty = String(said.last ?? "").replacingOccurrences(of: "/dev/", with: "")

    XCTAssertTrue(NativeControlChannel.isTerminalName(tty), tty)
    XCTAssertEqual(world.call("terminalOf", ["pid": pid]) as? String, tty)
  }

  /// After every change Dart says which ttys its consoles have and which one
  /// the centre shows; the host keeps that and answers from it.
  func testTheConsolesTerminalsAreKeptWithTheOneTheCentreShows() {
    let world = World()

    XCTAssertNil(
      world.call(
        "consoleTerminals", ["ttys": ["ttys012", "ttys013"], "shown": "ttys013"] as [String: Any]))
    XCTAssertNil(
      world.call("consoleTerminals", ["ttys": ["ttys012"], "shown": NSNull()] as [String: Any]))
    XCTAssertNil(world.call("consoleTerminals", ["ttys": [String]()]))
    XCTAssertNil(world.call("consoleTerminals", ["ttys": [String](), "terminals": 2] as [String: Any]))
    // The window's terminals by their ttys, a name of another shape dropped.
    XCTAssertNil(
      world.call(
        "consoleTerminals",
        ["ttys": [String](), "terminals": 2, "terminal_ttys": ["ttys020", "ttys2; x"]]
          as [String: Any]))

    XCTAssertEqual(
      world.consoleTerminals,
      [
        ConsoleMirror(ttys: ["ttys012", "ttys013"], shown: "ttys013"),
        ConsoleMirror(ttys: ["ttys012"], shown: nil),
        ConsoleMirror(ttys: [], shown: nil),
        ConsoleMirror(ttys: [], shown: nil, windowTerminals: 2),
        ConsoleMirror(ttys: [], shown: nil, windowTerminals: 2, windowTtys: ["ttys020"]),
      ])
  }

  /// The whole way from Dart's word to the terminal the owner is in: with a
  /// terminal of the window in the centre he is in it, as in a console. The
  /// channel dropped such a terminal between two ends that each took it, and
  /// a codex went on calling the owner who sat in it.
  func testTheOwnerIsInTheTerminalOfTheWindowTheCentreShows() throws {
    let world = World()
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.keyed(true)
    func ownerTerminal(shown: String) throws -> String? {
      XCTAssertNil(
        world.call(
          "consoleTerminals",
          [
            "ttys": ["ttys012"], "shown": shown, "terminals": 1, "terminal_ttys": ["ttys020"],
          ] as [String: Any]))
      let told = try XCTUnwrap(world.consoleTerminals.last)
      consoles.remember(
        ttys: told.ttys, shown: told.shown, windowTerminals: told.windowTerminals,
        windowTtys: told.windowTtys)
      return consoles.ownerTerminal()
    }

    XCTAssertEqual(try ownerTerminal(shown: "ttys020"), "ttys020")
    XCTAssertEqual(try ownerTerminal(shown: "ttys012"), "ttys012")
    XCTAssertNil(try ownerTerminal(shown: "ttys041"), "a terminal of no one's here")
  }

  /// A banner and a press by tty reach a command line through the terminals,
  /// so a name of another shape is not kept, and nor is a centre that shows
  /// one.
  func testATerminalOfTheWrongShapeIsNotKeptAmongTheConsoles() throws {
    let world = World()

    XCTAssertNil(
      world.call(
        "consoleTerminals",
        ["ttys": ["ttys012", "ttys41", "/dev/ttys013", "ttys014; rm -rf /"], "shown": "ttys41"]
          as [String: Any]))
    let error = try XCTUnwrap(
      world.call("consoleTerminals", ["ttys": "ttys012"]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.consoleTerminals, [ConsoleMirror(ttys: ["ttys012"], shown: nil)])
  }

  /// The console's journal is Dart's to write and the host's to keep: the
  /// line goes on as it came.
  func testAConsoleLineGoesToTheJournalAsItCame() throws {
    let world = World()

    XCTAssertNil(world.call("consoleNote", ["line": "console 19826431: opened"]))
    let error = try XCTUnwrap(world.call("consoleNote", [:]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.consoleNotes, ["console 19826431: opened"])
  }

  /// The consoles are Dart's now: the host neither opens nor closes one.
  func testTheHostNoLongerOpensOrClosesAConsole() {
    let world = World()

    XCTAssertEqual(
      world.call("openConsole", ["job_id": "19826431"]) as? NSObject, FlutterMethodNotImplemented)
    XCTAssertEqual(
      world.call("closeConsole", ["tty": "ttys041"]) as? NSObject, FlutterMethodNotImplemented)
  }

  func testTheWindowsTitleAndItsNarrowestWidthAreHandedOn() throws {
    let world = World()

    XCTAssertNil(world.call("setWindowTitle", ["title": "saqlume — Обзор"]))
    XCTAssertNil(world.call("setMinimumWindowSize", ["width": 970.0, "height": 480.0]))
    let error = try XCTUnwrap(world.call("setMinimumWindowSize", ["width": 970.0]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.windowTitles, ["saqlume — Обзор"])
    XCTAssertEqual(world.minimumSizes, [NSSize(width: 970, height: 480)])
  }

  /// The About panel's lines, which the window hands over in a debug build.
  func testTheAboutPanelsLinesAreHandedOn() throws {
    let world = World()

    XCTAssertNil(
      world.call("setAboutLines", ["lines": ["Built 4 Sep 22:14", "Helper 5 Sep 00:05"]]))
    XCTAssertNil(world.call("setAboutLines", ["lines": [String]()]))
    let error = try XCTUnwrap(world.call("setAboutLines", ["lines": "Built"]) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.aboutLines, [["Built 4 Sep 22:14", "Helper 5 Sep 00:05"], []])
  }

  /// The words of the «View» menu travel with ⌘Q's, so a change of language
  /// reaches the whole bar at once — and all of them or none: translated words
  /// beside an English one read as a bug.
  func testTheViewMenusWordsTravelTogetherOrNotAtAll() {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
    ]
    let view: [String: Any] = [
      "viewOverview": "Обзор", "viewAlerts": "Происшествия",
      "viewHealth": "Здоровье",
      "viewPreferences": "Настройки…", "viewFile": "Файл", "viewNewSession": "Новая сессия…",
      "viewNewSessionInFolder": "Новая сессия в папке", "viewTerminal": "Терминал",
    ]
    // A build of Dart from before «File»: the menu keeps its English. And
    // one from before the recent folders.
    var older = view
    older["viewFile"] = nil
    var beforeFolders = view
    beforeFolders["viewNewSessionInFolder"] = nil

    _ = world.call("setMenuWords", words.merging(view) { $1 })
    _ = world.call("setMenuWords", words.merging(["viewOverview": "Обзор"]) { $1 })
    _ = world.call("setMenuWords", words.merging(older) { $1 })
    _ = world.call("setMenuWords", words.merging(beforeFolders) { $1 })

    XCTAssertEqual(
      world.viewLabels,
      [ViewMenuLabels(
        overview: "Обзор", alerts: "Происшествия",
        health: "Здоровье", preferences: "Настройки…",
        quit: "q", file: "Файл", newSession: "Новая сессия…",
        newSessionInFolder: "Новая сессия в папке", terminal: "Терминал")])
  }

  /// The bottom terminal's item: its word with the others', all or none, and
  /// whether it is available, which Dart says on a change only.
  func testTheChannelPassesTheTerminalWord() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "r", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call("setMenuWords", words.merging(["viewTerminal": "Терминал"]) { $1 })
    XCTAssertNil(world.call("setTerminalMenuAvailable", ["available": true]))
    XCTAssertNil(world.call("setTerminalMenuAvailable", ["available": false]))
    let missing = try XCTUnwrap(
      world.call("setTerminalMenuAvailable", [String: Any]()) as? FlutterError)

    XCTAssertEqual(world.viewLabels.map(\.terminal), ["Терминал"])
    XCTAssertEqual(world.terminalMenu, [true, false])
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// «Tools → Delete the Tracker of …» comes under the title the window
  /// gives it, and goes unavailable with none; its plain words come with the
  /// View menu's, and a Dart of before them leaves the English ones.
  func testTheTrackerItemTakesItsTitleOrNone() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "r", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i", "viewTerminal": "t",
    ]

    XCTAssertNil(world.call("setTrackerMenu", ["title": "Удалить трекер проекта saqlume…"]))
    XCTAssertNil(world.call("setTrackerMenu", ["title": NSNull()]))
    XCTAssertNil(world.call("setTrackerMenu", [String: Any]()))
    _ = world.call("setMenuWords", words)
    _ = world.call("setMenuWords", words.merging(["viewRemoveTracker": "Удалить трекер…"]) { $1 })

    XCTAssertEqual(world.trackerMenu, ["Удалить трекер проекта saqlume…", nil, nil])
    XCTAssertEqual(
      world.viewLabels.map(\.removeTracker), ["Delete Tracker…", "Удалить трекер…"])
  }

  /// The window tells the host which signs it draws; a word the host does
  /// not know is a bad call, not robots.
  func testTheSignStyleMenuTakesOnlyKnownStyles() throws {
    let world = World()

    XCTAssertNil(world.call("setSignStyleMenu", ["style": "cups"]))
    XCTAssertNil(world.call("setSignStyleMenu", ["style": "robots"]))
    let unknown = try XCTUnwrap(
      world.call("setSignStyleMenu", ["style": "teapots"]) as? FlutterError)
    let missing = try XCTUnwrap(
      world.call("setSignStyleMenu", [String: Any]()) as? FlutterError)

    XCTAssertEqual(world.signStyleMenu, [.cups, .robots])
    XCTAssertEqual(unknown.code, "bad_arguments")
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// «Signs», «Robots» and «Cups» come with the View menu's words; a Dart
  /// of before them leaves the English ones.
  func testTheSignsWordsComeWithTheViewMenuWords() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "r", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i", "viewTerminal": "t",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call(
      "setMenuWords",
      words.merging(["viewSigns": "Значки", "viewRobots": "Роботы", "viewCups": "Чашки"]) { $1 })

    XCTAssertEqual(world.viewLabels.map(\.signs), ["Signs", "Значки"])
    XCTAssertEqual(world.viewLabels.map(\.robots), ["Robots", "Роботы"])
    XCTAssertEqual(world.viewLabels.map(\.cups), ["Cups", "Чашки"])
  }

  /// The words of the right panel's tabs under «Panels» come with the View
  /// menu's words; a Dart of before them leaves the English ones.
  func testTheTabsWordsComeWithTheViewMenuWords() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "Здоровье", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i", "viewTerminal": "t",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call(
      "setMenuWords",
      words.merging([
        "viewExplorer": "Проводник", "viewSource": "Исходники", "viewTracker": "Дела",
        "viewRoutines": "Сценарии", "viewQueues": "Очереди", "viewChangesTab": "Изменения",
      ]) { $1 })

    XCTAssertEqual(world.viewLabels.map(\.explorer), ["Explorer", "Проводник"])
    XCTAssertEqual(world.viewLabels.map(\.health), ["Здоровье", "Здоровье"])
    XCTAssertEqual(world.viewLabels.map(\.source), ["Source Control", "Исходники"])
    XCTAssertEqual(world.viewLabels.map(\.tracker), ["Tracker", "Дела"])
    XCTAssertEqual(world.viewLabels.map(\.routines), ["Routines", "Сценарии"])
    XCTAssertEqual(world.viewLabels.map(\.queues), ["Queues", "Очереди"])
    XCTAssertEqual(world.viewLabels.map(\.changesTab), ["Changes", "Изменения"])
  }

  /// «View → Animation»: its word with the others', English from a Dart of
  /// before it, and whether the signs move, which Dart says on a change only.
  func testTheChannelPassesTheAnimationWordAndTick() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "r", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i", "viewTerminal": "t",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call("setMenuWords", words.merging(["viewAnimation": "Анимация"]) { $1 })
    XCTAssertNil(world.call("setSignMotionMenu", ["on": false]))
    XCTAssertNil(world.call("setSignMotionMenu", ["on": true]))
    let missing = try XCTUnwrap(
      world.call("setSignMotionMenu", [String: Any]()) as? FlutterError)

    XCTAssertEqual(world.viewLabels.map(\.animation), ["Animation", "Анимация"])
    XCTAssertEqual(world.signMotionMenu, [false, true])
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// The shortcuts of the settings file (task 564): all of a call or none.
  func testTheMenusShortcutsAreHandedOnWhenAllAreKnown() throws {
    let world = World()
    let keys: [String: Any] = ["key": "f5", "control": false, "option": true, "shift": true]

    XCTAssertNil(
      world.call("setMenuKeys", ["keys.new_session": keys, "keys.terminal": NSNull()]))
    let unknown = try XCTUnwrap(
      world.call(
        "setMenuKeys", ["keys.terminal": NSNull(), "keys.history": keys.merging(["key": "f13"]) { $1 }])
        as? FlutterError)

    XCTAssertEqual(unknown.code, "bad_arguments")
    XCTAssertEqual(world.menuKeys.count, 1)
    let told = try XCTUnwrap(world.menuKeys.first)
    XCTAssertEqual(told["keys.new_session"], MenuKeys(keys))
    XCTAssertEqual(MenuKeys(keys)?.mask, [.command, .option, .shift])
    XCTAssertEqual(MenuKeys(keys)?.equivalent, "\u{F708}")
    XCTAssertEqual(told["keys.terminal"], .some(nil))
  }

  /// «File → Open in Code Editor» and «Show in Finder»: their words with the
  /// others', English from a Dart of before them, and whether each has a
  /// folder, which Dart says on a change only. See
  /// `docs/records/2026-10-24-open-in-editor-design.md`.
  func testTheChannelPassesTheFolderItemsWordsAndWhetherTheyHaveAFolder() throws {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
      "viewOverview": "o", "viewAlerts": "a",
      "viewHealth": "r", "viewPreferences": "p", "viewFile": "f", "viewNewSession": "n",
      "viewNewSessionInFolder": "i", "viewTerminal": "t",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call(
      "setMenuWords",
      words.merging([
        "viewOpenInEditor": "Открыть в редакторе кода", "viewRevealInFinder": "Показать в Finder",
      ]) { $1 })
    XCTAssertNil(world.call("setFolderMenu", ["editor": false, "finder": true]))
    XCTAssertNil(world.call("setFolderMenu", ["editor": true, "finder": true]))
    let missing = try XCTUnwrap(
      world.call("setFolderMenu", ["editor": true]) as? FlutterError)

    XCTAssertEqual(
      world.viewLabels.map(\.openInEditor), ["Open in Code Editor", "Открыть в редакторе кода"])
    XCTAssertEqual(world.viewLabels.map(\.revealInFinder), ["Show in Finder", "Показать в Finder"])
    XCTAssertEqual(world.folderMenu, ["false true", "true true"])
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// «View → Panels» in the order of the window's column (task 663).
  func testTheChannelPassesThePanelsOfTheMenu() throws {
    let world = World()

    XCTAssertNil(
      world.call(
        "setMenuPanels",
        [
          "panels": [
            ["id": "health"],
            ["id": "own:00000001", "title": "Monitoring", "symbol": "gauge"],
            ["title": "Nobody"],
          ]
        ]))
    let missing = try XCTUnwrap(world.call("setMenuPanels", [String: Any]()) as? FlutterError)

    XCTAssertEqual(
      world.menuPanels,
      [
        [
          MenuPanel(id: "health", title: nil, symbol: nil),
          MenuPanel(id: "own:00000001", title: "Monitoring", symbol: "gauge"),
        ]
      ])
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// «View → Panels → Changes»: whether the centre shows changes to list.
  func testTheChannelPassesWhetherThereAreChangesToList() throws {
    let world = World()

    XCTAssertNil(world.call("setChangesMenu", ["available": true]))
    XCTAssertNil(world.call("setChangesMenu", ["available": false]))
    let missing = try XCTUnwrap(
      world.call("setChangesMenu", [String: Any]()) as? FlutterError)

    XCTAssertEqual(world.changesMenu, [true, false])
    XCTAssertEqual(missing.code, "bad_arguments")
  }

  /// The rest of the bar, word by word: a Dart of before them sends none,
  /// and a word that is not a string is not one.
  func testTheChannelPassesTheMenuBarsWords() {
    let world = World()
    let words: [String: Any] = [
      "quit": "q",
    ]

    _ = world.call("setMenuWords", words)
    _ = world.call(
      "setMenuWords",
      words.merging(["menuBar": ["edit": "Правка", "help": "Справка", "zoom": 3]]) { $1 })

    XCTAssertEqual(world.menuBarWords, [["edit": "Правка", "help": "Справка"]])
  }

  /// The data is gone, and so is the window's memory of how it was laid out
  /// and of what it launched: the next launch is a first one. Only once the
  /// folder is in the Trash — a refusal or a failure leaves everything where
  /// it was.
  func testRemovingTheDataForgetsTheWindowOnlyWhenItWorked() throws {
    /// A world whose window remembers a launch, in a defaults domain of its
    /// own: the real one has the owner's launches in it.
    func remembering(_ name: String) throws -> (World, UserDefaults) {
      let suite = "NativeControlChannelTests.trash.\(name)"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defaults.removePersistentDomain(forName: suite)
      addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
      let world = World()
      world.memory = AppMemory(defaults: defaults)
      world.memory?.rememberLaunchMemory("{\"seeded\":true}")
      return (world, defaults)
    }

    let (refused, refusedDefaults) = try remembering("refused")
    refused.helperSocketExists = true
    _ = refused.call("trashLocalData")
    XCTAssertEqual(refused.windowForgotten, 0)
    XCTAssertEqual(refusedDefaults.string(forKey: "launchMemory"), "{\"seeded\":true}")

    let (failed, failedDefaults) = try remembering("failed")
    failed.trashFailure = NSError(domain: NSCocoaErrorDomain, code: 513)
    _ = failed.call("trashLocalData")
    XCTAssertEqual(failed.windowForgotten, 0)
    XCTAssertEqual(failedDefaults.string(forKey: "launchMemory"), "{\"seeded\":true}")

    let (removed, removedDefaults) = try remembering("removed")
    XCTAssertNil(removed.call("trashLocalData"))
    XCTAssertEqual(removed.windowForgotten, 1)
    XCTAssertNil(removedDefaults.string(forKey: "launchMemory"))
  }

  /// An agent's window, found by the app's name and a part of its title, and
  /// a picture of it or of the main display. The arguments are checked here,
  /// what the system says is passed on: a missing right to record the screen
  /// is its own word, so the agent can ask the owner for it.
  func testAWindowIsFoundAndTheScreenOrTheWindowPictured() throws {
    let world = World()
    world.foundWindow = ScreenCaptureWindow(id: 42, app: "Simulator", title: "iPhone 16")
    world.picture = .success(Data([0x89, 0x50, 0x4E, 0x47]))

    let found = try XCTUnwrap(
      world.call("findWindow", ["app": "Simulator", "title": "iPhone"]) as? [String: Any])
    let screen = try XCTUnwrap(world.call("capturePng", ["scale": 1]) as? FlutterStandardTypedData)
    let window = try XCTUnwrap(
      world.call("capturePng", ["window_id": 42, "scale": 2]) as? FlutterStandardTypedData)
    world.foundWindow = nil
    let missing = world.call("findWindow", ["app": "Simulator"])
    world.picture = .failure(.recordingNeeded)
    let refused = try XCTUnwrap(world.call("capturePng", ["scale": 1]) as? FlutterError)
    world.picture = .failure(.failed("the window has gone"))
    let failed = try XCTUnwrap(world.call("capturePng", ["window_id": 42, "scale": 1]) as? FlutterError)

    XCTAssertEqual(found["id"] as? Int, 42)
    XCTAssertEqual(found["app"] as? String, "Simulator")
    XCTAssertEqual(found["title"] as? String, "iPhone 16")
    XCTAssertEqual(screen.data, Data([0x89, 0x50, 0x4E, 0x47]))
    XCTAssertEqual(window.data, Data([0x89, 0x50, 0x4E, 0x47]))
    XCTAssertNil(missing)
    XCTAssertEqual(refused.code, "screen_recording_needed")
    XCTAssertEqual(failed.code, "capture_failed")
    XCTAssertEqual(failed.message, "the window has gone")
    XCTAssertEqual(world.searches.map(\.app), ["Simulator", "Simulator"])
    XCTAssertEqual(world.searches.map(\.title), ["iPhone", nil])
    XCTAssertEqual(world.pictures.map(\.window), [nil, 42, nil, 42])
    XCTAssertEqual(world.pictures.map(\.scale), [1, 2, 1, 1])
  }

  func testAPictureWithBrokenArgumentsIsRefused() throws {
    let world = World()
    let broken: [(String, [String: Any])] = [
      ("findWindow", [:]),
      ("findWindow", ["app": ""]),
      ("findWindow", ["app": String(repeating: "a", count: 201)]),
      ("findWindow", ["app": "Simulator", "title": ""]),
      ("findWindow", ["app": "Simulator", "title": 3]),
      ("capturePng", ["scale": 3]),
      ("capturePng", ["scale": "1"]),
      ("capturePng", ["scale": 1, "window_id": -1]),
      ("capturePng", ["scale": 1, "window_id": "42"]),
    ]

    for (method, arguments) in broken {
      let error = try XCTUnwrap(world.call(method, arguments) as? FlutterError, "\(method) \(arguments)")
      XCTAssertEqual(error.code, "bad_arguments", "\(method) \(arguments)")
    }
    XCTAssertTrue(world.searches.isEmpty)
    XCTAssertTrue(world.pictures.isEmpty)
  }

  /// The consent plaque for the panel in a corner of the screen: its lines
  /// whole, or nothing to take it down. A plaque with a line missing is a
  /// caller with a bug, and the panel keeps what it had.
  func testTheConsentPlaqueIsHandedOnWholeOrTakenDown() throws {
    let world = World()
    let wire: [String: Any] = [
      "sessionId": "session-1", "title": "Сессия «bench17» просит запустить команду от имени Saqlume:",
      "command": "sh run.sh", "reason": "«Замеры»", "waiting": "ещё 1",
      "remember": "Запомнить ответ для всех сессий", "deny": "Отказать", "allow": "Разрешить",
      "tooltip": "Открыть сессию",
      "tooLong": "Команда слишком длинная для этой плашки. Чтобы прочитать её целиком и ответить, откройте окно.",
    ]

    XCTAssertNil(world.call("setConsentPlaque", wire))
    XCTAssertNil(world.call("setConsentPlaque"))
    var broken = wire
    broken["deny"] = nil
    let error = try XCTUnwrap(world.call("setConsentPlaque", broken) as? FlutterError)

    XCTAssertEqual(error.code, "bad_arguments")
    XCTAssertEqual(world.consentPlaques.count, 2)
    XCTAssertEqual(world.consentPlaques.first??.sessionId, "session-1")
    XCTAssertEqual(world.consentPlaques.first??.waiting, "ещё 1")
    XCTAssertNil(world.consentPlaques.first??.alsoAsked)
    XCTAssertEqual(world.consentPlaques.first??.allow, "Разрешить")
    XCTAssertNil(world.consentPlaques.last!)
  }

  /// A picture refused as too large is kept for «Make smaller», each
  /// refusal in a file of its own that its field names back, so a picture
  /// copied since or refused in another comment is not the one made smaller
  /// (task 416 and its review); made smaller, the kept one goes. The owner's
  /// own file is never taken for one. A pasteboard of the case's own, so the
  /// owner's is never touched.
  func testARefusedPictureIsKeptForMakeSmallerInAFileOfItsOwn() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("refused-\(UUID().uuidString)").path
    addTeardownBlock { try? FileManager.default.removeItem(atPath: folder) }
    func refuse(_ data: Data, keep: Bool = true) -> String? {
      let answered = expectation(description: "the refusal")
      var kept: String?
      NativeControlChannel.answer(writing: .data(data, ext: "png"), into: folder, keepRefused: keep)
      { answer in
        let refusal = answer as? FlutterError
        XCTAssertEqual(refusal?.code, "image_too_large")
        kept = refusal?.details as? String
        answered.fulfill()
      }
      wait(for: [answered], timeout: 5)
      return kept
    }
    let large = NativeControlChannel.largestPicture + 1
    let first = try XCTUnwrap(refuse(Data(repeating: 1, count: large)), "the refusal names its copy")
    let second = try XCTUnwrap(refuse(Data(repeating: 2, count: large)))
    XCTAssertNotEqual(first, second)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: first)).first, 1, "the first stays the first's")
    XCTAssertTrue(NativeControlChannel.isKeptRefusal(first, in: folder))
    XCTAssertNil(refuse(Data(count: large), keep: false), "kept only where it is offered smaller")

    // Not kept, it is a picture not written: no «Make smaller» reads the
    // clipboard changed since (review of task 416, round 2).
    let blocked = URL(fileURLWithPath: folder).appendingPathComponent("a-file").path
    try Data().write(to: URL(fileURLWithPath: blocked))
    let unkept = expectation(description: "the refusal not kept")
    NativeControlChannel.answer(
      writing: .data(Data(count: large), ext: "png"), into: blocked, keepRefused: true
    ) { answer in
      XCTAssertEqual((answer as? FlutterError)?.code, "paste_failed")
      unkept.fulfill()
    }
    wait(for: [unkept], timeout: 5)

    // The field names its own back, whatever the clipboard holds by then.
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("saqlume-test-\(UUID().uuidString)"))
    addTeardownBlock { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    pasteboard.setData(Data([1, 2, 3]), forType: .png)
    guard case let .file(url, _)? = NativeControlChannel.pictureToShrink(source: first, pasteboard: pasteboard)
    else { return XCTFail("the file named") }
    XCTAssertEqual(url.path, first)

    // Made smaller, a kept one goes; the owner's own file stays.
    let picture = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 300, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
    let kept = URL(fileURLWithPath: folder).appendingPathComponent("refused-small.png")
    let owners = URL(fileURLWithPath: folder).appendingPathComponent("owners.png")
    try picture.write(to: kept)
    try picture.write(to: owners)
    for source in [kept, owners] {
      XCTAssertNotNil(
        NativeControlChannel.shrunk(.file(source, ext: ""), source: source.path, into: folder))
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the refusal kept went")
    XCTAssertTrue(FileManager.default.fileExists(atPath: owners.path), "the owner's file stays")
  }

  func testAnUnknownMethodIsNotSilentlyAccepted() {
    let world = World()

    XCTAssertEqual(world.call("stopEverything") as? NSObject, FlutterMethodNotImplemented)
  }

  /// The first line a child writes. Read until the line ends or the child's
  /// output does, so a child that never starts cannot hold the suite.
  private func firstLine(of output: FileHandle) -> String {
    var text = ""
    while !text.contains(where: \.isNewline) {
      let chunk = output.availableData
      if chunk.isEmpty { break }
      text += String(decoding: chunk, as: UTF8.self)
    }
    return text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
  }
}

/// What the host was told of the consoles, once.
private struct ConsoleMirror: Equatable {
  let ttys: [String]
  let shown: String?
  var windowTerminals = 0
  var windowTtys: [String] = []
}

/// The channel with every collaborator it talks to replaced by something the
/// test can watch.
private final class World {
  let helper = FakeLoginService()
  let mainApp = FakeLoginService()
  let dataDirectory = URL(fileURLWithPath: "/Users/tester/Library/Application Support/Saqlume")
  /// None unless a case gives one: the cases of the data alone see the data
  /// alone go.
  var logDirectory: URL?
  var cacheDirectories: [URL] = []
  let appBundle = URL(fileURLWithPath: "/Applications/saqlume.app")
  var runsFromReadOnlyVolume = false
  /// How the channel quit: whether the owner had answered already.
  var quits: [Bool] = []

  var helperSocketExists = false
  var trashFailure: Error?
  /// The folders the Trash refuses, by name.
  var trashRefuses: Set<String> = []
  var trashed: [URL] = []
  var loginItemsSettingsOpenings = 0
  var posted: [OwnerNotification] = []
  var withdrawn: [String] = []
  var delivered: [String] = []
  var activatedTtys: [String] = []
  var terminalOutcome: TerminalActivation = .noTerminal
  var ownerTerminal: String?
  var rememberedTheme: String?
  var rememberedThemes: [String] = []
  var storedLayout: String?
  var writtenLayouts: [String] = []
  var windowForgotten = 0
  /// The window's memory of the owner taking the helper off (task 430).
  var helperWithdrawn = false
  /// A real memory behind `forgetWindow`, for the case about what «Remove
  /// local data» takes.
  var memory: AppMemory?
  var storedLaunchMemory: String?
  var writtenLaunchMemories: [String] = []
  var storedBottomTerminals: String?
  var writtenBottomTerminals: [String] = []
  /// What the fake panel answers, a turn of the run loop after it is asked.
  var chosenFolder: String?
  var folderQuestions: [Bool] = []
  var folderStarts: [String?] = []
  /// What the fake panel of a command answers, a turn of the run loop later.
  var chosenCommandFile: String?
  var commandFileStarts: [String] = []
  var recentFolders: [[(path: String, title: String)]] = []
  var terminalsByPid: [pid_t: String] = [:]
  /// The real kernel instead of [terminalsByPid].
  var asksTheKernel = false
  var askedPids: [pid_t] = []
  var childrenByPid: [pid_t: [String]] = [:]
  var askedShells: [pid_t] = []
  var foldersByPid: [pid_t: String] = [:]
  var askedFolders: [pid_t] = []
  var viewerWordsByPid: [pid_t: String] = [:]
  var askedViewers: [pid_t] = []
  var consoleTerminals: [ConsoleMirror] = []
  var consoleNotes: [String] = []
  var windowTitles: [String] = []
  var minimumSizes: [NSSize] = []
  var viewLabels: [ViewMenuLabels] = []
  var aboutLines: [[String]] = []
  var foundWindow: ScreenCaptureWindow?
  var recordingAllowed = false
  var windowInSight = true
  var selectedInFinder: [URL] = []
  var screenRecordingRequests = 0
  var searches: [(app: String, title: String?)] = []
  var picture: Result<Data, ScreenCaptureFailure> = .failure(.failed("no picture in this case"))
  var pictures: [(window: UInt32?, scale: Int)] = []
  var consentPlaques: [ConsentPlaqueText?] = []
  var terminalMenu: [Bool] = []
  var menuKeys: [[String: MenuKeys?]] = []
  var signMotionMenu: [Bool] = []
  var signStyleMenu: [SignStyle] = []
  var folderMenu: [String] = []
  var changesMenu: [Bool] = []
  var menuPanels: [[MenuPanel]] = []
  var trackerMenu: [String?] = []
  var menuBarWords: [[String: String]] = []
  /// True unless a case says otherwise: the ordinary machine is the app the
  /// owner installed, working out of his own home.
  var servesTheAccountsOwnInstallation = true

  private lazy var channel = NativeControlChannel(
    helperService: helper,
    mainAppService: mainApp,
    dataDirectory: dataDirectory,
    logDirectory: logDirectory,
    cacheDirectories: cacheDirectories,
    appBundle: appBundle,
    runsFromReadOnlyVolume: { [unowned self] in runsFromReadOnlyVolume },
    servesTheAccountsOwnInstallation: servesTheAccountsOwnInstallation,
    helperSocketExists: { [unowned self] in helperSocketExists },
    moveToTrash: { [unowned self] url in
      if let trashFailure { throw trashFailure }
      if trashRefuses.contains(url.lastPathComponent) {
        throw NSError(domain: NSCocoaErrorDomain, code: 513)
      }
      trashed.append(url)
    },
    showLoginItemsSettings: { [unowned self] in loginItemsSettingsOpenings += 1 },
    postNotification: { [unowned self] notification in posted.append(notification) },
    withdrawNotification: { [unowned self] id in withdrawn.append(id) },
    deliveredNotifications: { [unowned self] answer in
      // The centre answers from a queue of its own, a turn later.
      let delivered = delivered
      DispatchQueue.global().async { answer(delivered) }
    },
    activateTerminal: { [unowned self] tty in
      activatedTtys.append(tty)
      return terminalOutcome
    },
    ownerTerminal: { [unowned self] in ownerTerminal },
    rememberedTheme: { [unowned self] in rememberedTheme },
    rememberTheme: { [unowned self] theme in rememberedThemes.append(theme) },
    windowLayout: { [unowned self] in storedLayout },
    rememberWindowLayout: { [unowned self] layout in writtenLayouts.append(layout) },
    forgetWindow: { [unowned self] in
      windowForgotten += 1
      memory?.forgetWindow()
    },
    helperWithdrawn: { [unowned self] in helperWithdrawn },
    markHelperWithdrawn: { [unowned self] in helperWithdrawn = $0 },
    terminalOf: { [unowned self] pid in
      askedPids.append(pid)
      return asksTheKernel ? TerminalOwner.controllingTerminal(of: pid) : terminalsByPid[pid]
    },
    shellChildren: { [unowned self] pid in
      askedShells.append(pid)
      return childrenByPid[pid]
    },
    shellFolder: { [unowned self] pid in
      askedFolders.append(pid)
      return foldersByPid[pid]
    },
    viewerWord: { [unowned self] pid in
      askedViewers.append(pid)
      return viewerWordsByPid[pid]
    },
    consoleTerminals: { [unowned self] ttys, shown, windowTerminals, windowTtys in
      consoleTerminals.append(
        ConsoleMirror(
          ttys: ttys, shown: shown, windowTerminals: windowTerminals, windowTtys: windowTtys))
    },
    consoleNote: { [unowned self] line in consoleNotes.append(line) },
    setWindowTitle: { [unowned self] title in windowTitles.append(title) },
    setMinimumWindowSize: { [unowned self] size in minimumSizes.append(size) },
    applyViewMenuLabels: { [unowned self] labels in viewLabels.append(labels) },
    setAboutLines: { [unowned self] lines in aboutLines.append(lines) },
    launchMemory: { [unowned self] in storedLaunchMemory },
    rememberLaunchMemory: { [unowned self] text in writtenLaunchMemories.append(text) },
    bottomTerminals: { [unowned self] in storedBottomTerminals },
    rememberBottomTerminals: { [unowned self] text in writtenBottomTerminals.append(text) },
    chooseFolder: { [unowned self] hidden, startingAt, done in
      folderQuestions.append(hidden)
      folderStarts.append(startingAt)
      let folder = chosenFolder
      DispatchQueue.main.async { done(folder) }
    },
    chooseCommandFile: { [unowned self] startingAt, done in
      commandFileStarts.append(startingAt)
      let file = chosenCommandFile
      DispatchQueue.main.async { done(file) }
    },
    setRecentFolders: { [unowned self] folders in recentFolders.append(folders) },
    findWindow: { [unowned self] app, title, done in
      searches.append((app, title))
      done(.success(foundWindow))
    },
    capturePng: { [unowned self] window, scale, done in
      pictures.append((window, scale))
      done(picture)
    },
    mayRecordScreen: { [unowned self] in recordingAllowed },
    askForScreenRecording: { [unowned self] in screenRecordingRequests += 1 },
    setConsentPlaque: { [unowned self] plaque in consentPlaques.append(plaque) },
    setTerminalMenuAvailable: { [unowned self] available in terminalMenu.append(available) },
    setMenuKeys: { [unowned self] keys in menuKeys.append(keys) },
    setSignMotionMenu: { [unowned self] on in signMotionMenu.append(on) },
    setSignStyleMenu: { [unowned self] style in signStyleMenu.append(style) },
    setFolderMenu: { [unowned self] editor, finder in folderMenu.append("\(editor) \(finder)") },
    setChangesMenu: { [unowned self] available in changesMenu.append(available) },
    setMenuPanels: { [unowned self] panels in menuPanels.append(panels) },
    setTrackerMenu: { [unowned self] title in trackerMenu.append(title) },
    applyMenuBarWords: { [unowned self] words in menuBarWords.append(words) },
    windowInSight: { [unowned self] in windowInSight },
    selectInFinder: { [unowned self] url in selectedInFinder.append(url) },
    quit: { [unowned self] asked in quits.append(asked) })

  func call(_ method: String, _ arguments: Any? = nil) -> Any? {
    var captured: Any?
    var answered = false
    channel.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { result in
      captured = result
      answered = true
    }
    // Most routes answer before `handle` returns. The one that runs another
    // program answers from a background queue — so that a click does not stop
    // both windows while cmux thinks — and its answer comes back on the main
    // queue, which is this thread: the run loop is given its turn until it
    // lands.
    let deadline = Date().addingTimeInterval(2)
    while !answered, Date() < deadline {
      RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    XCTAssertTrue(answered, "\(method) never answered its caller")
    return captured
  }

  /// Asks without waiting: `handle` returns and the answer comes when it comes.
  func ask(_ method: String, _ arguments: Any? = nil, answer: @escaping (Any?) -> Void) {
    channel.handle(FlutterMethodCall(methodName: method, arguments: arguments), result: answer)
  }

  /// Gives the run loop its turns until [done] holds, or two seconds pass.
  func waitUntil(_ what: String, _ done: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    while !done(), Date() < deadline {
      RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    XCTAssertTrue(done(), "\(what) never answered its caller")
  }
}

private final class FakeLoginService: LoginService {
  var status: SMAppService.Status = .notRegistered
  var statusAfterRegister: SMAppService.Status?
  var statusAfterUnregister: SMAppService.Status?
  var registerFailure: Error?
  var unregisterFailure: Error?
  var registrations = 0
  var unregistrations = 0
  /// Holds the status until a case signals it, as a slow system service would;
  /// two seconds at most, so a channel that waits on it fails rather than hangs.
  var statusGate: DispatchSemaphore?
  /// How long a registration takes, as a slow system service would.
  var registerDelay: TimeInterval = 0

  var registrationStatus: SMAppService.Status {
    _ = statusGate?.wait(timeout: .now() + 2)
    return status
  }

  func register() throws {
    if registerDelay > 0 { Thread.sleep(forTimeInterval: registerDelay) }
    if let registerFailure { throw registerFailure }
    registrations += 1
    if let statusAfterRegister { status = statusAfterRegister }
  }

  func unregister() throws {
    if let unregisterFailure { throw unregisterFailure }
    unregistrations += 1
    if let statusAfterUnregister { status = statusAfterUnregister }
  }
}

/// Where a press on a banner goes: where a press on its row goes, in the same
/// order.
final class BannerDestinationTests: XCTestCase {
  private struct Press {
    var activated: [String] = []
    var consoled: [String] = []
    var sessions: [String] = []
    var items: [String] = []
    var places: [String] = []
    var overviews = 0
  }

  private func press(_ destination: BannerDestination, terminalComes: Bool = true) -> Press {
    var press = Press()
    destination.open(
      activate: { tty in
        press.activated.append(tty)
        return terminalComes
      },
      openConsole: { job in press.consoled.append(job) },
      openSession: { session in press.sessions.append(session) },
      openItem: { item in press.items.append(item) },
      openSection: { section, anchor in press.places.append("\(section)/\(anchor ?? "-")") },
      overview: { press.overviews += 1 })
    return press
  }

  /// A codex thread no window shows: the window is handed its row.
  func testARowWithNoTerminalAndNoJobGoesToTheWindow() {
    let press = press(BannerDestination(session: "process-codex-502-0-1792676914243396"))
    XCTAssertEqual(press.sessions, ["process-codex-502-0-1792676914243396"])
    XCTAssertEqual(press.overviews, 0)

    let wrong = self.press(BannerDestination(session: "process; rm -rf /"))
    XCTAssertEqual(wrong.sessions, [])
    XCTAssertEqual(wrong.overviews, 1)
  }

  /// A banner of a tracker's task whose stage's time ran out (task 72): the
  /// window is handed the task's tab, and a name of another shape is not
  /// followed.
  func testATrackersTaskGoesToTheWindow() {
    let press = press(BannerDestination(item: "tracker:/Users/a/my project#72"))
    XCTAssertEqual(press.items, ["tracker:/Users/a/my project#72"])
    XCTAssertEqual(press.overviews, 0)

    for wrong in ["tracker:#72", "tracker:/a#", "tracker:/a#7x", "file:/a#72", "tracker:/a#1234567890"] {
      let pressed = self.press(BannerDestination(item: wrong))
      XCTAssertEqual(pressed.items, [], wrong)
      XCTAssertEqual(pressed.overviews, 1, wrong)
    }
  }

  /// The case of TODO.md, 2026-11-13: the banner about the hooks opened the
  /// window, and not the settings with the hooks.
  func testAPlaceOpensThatPlaceOfTheWindow() {
    let press = press(BannerDestination(section: "settings", anchor: "hooks"))
    XCTAssertEqual(press.places, ["settings/hooks"])
    XCTAssertEqual(press.overviews, 0)

    let page = self.press(BannerDestination(section: "settings"))
    XCTAssertEqual(page.places, ["settings/-"])

    let wrong = self.press(BannerDestination(section: "settings; rm -rf /", anchor: "hooks"))
    XCTAssertEqual(wrong.places, [])
    XCTAssertEqual(wrong.overviews, 1)

    let wrongAnchor = self.press(BannerDestination(section: "settings", anchor: "a b"))
    XCTAssertEqual(wrongAnchor.places, ["settings/-"])
  }

  func testATerminalThatComesForwardIsWhereItEnds() {
    let press = press(BannerDestination(tty: "ttys041"))
    XCTAssertEqual(press.activated, ["ttys041"])
    XCTAssertEqual(press.consoled, [])
    XCTAssertEqual(press.overviews, 0)
  }

  /// The case of 2026-10-16: a background job, no terminal, and the press
  /// opened the dashboard rather than the console.
  func testAJobNoTerminalShowsOpensInTheConsole() {
    let press = press(BannerDestination(job: "19826431"))
    XCTAssertEqual(press.activated, [])
    XCTAssertEqual(press.consoled, ["19826431"])
    XCTAssertEqual(press.overviews, 0)
  }

  /// A banner that names both: the terminal first, and when it stays behind
  /// the job's console — whether its viewer starts is the centre's to show.
  func testAJobIsTheConsolesEvenWhenItsTerminalStaysBehind() {
    let press = press(BannerDestination(tty: "ttys041", job: "19826431"), terminalComes: false)
    XCTAssertEqual(press.activated, ["ttys041"])
    XCTAssertEqual(press.consoled, ["19826431"])
    XCTAssertEqual(press.overviews, 0)
  }

  func testATerminalThatStaysBehindFallsBackToTheOverview() {
    let press = press(BannerDestination(tty: "ttys041"), terminalComes: false)
    XCTAssertEqual(press.activated, ["ttys041"])
    XCTAssertEqual(press.overviews, 1)
  }

  /// What comes back out of the notification centre is checked again: it
  /// keeps what it was given across launches, and a build that wrote other
  /// names may have put them there.
  func testNamesOfTheWrongShapeAreNotFollowed() {
    let press = press(BannerDestination(tty: "ttys041; rm -rf /", job: "1982643; x"))
    XCTAssertEqual(press.activated, [])
    XCTAssertEqual(press.consoled, [])
    XCTAssertEqual(press.overviews, 1)
  }

  /// The terminal and the job ride inside the notification and come back out
  /// of it as they went in.
  func testTheDestinationRidesInsideTheNotification() {
    for destination in [
      BannerDestination(tty: "ttys041"), BannerDestination(job: "19826431"), BannerDestination(),
      BannerDestination(session: "process-codex-502-0-1792676914243396"),
      BannerDestination(section: "settings", anchor: "hooks"),
      BannerDestination(item: "tracker:/Users/a/project#72"),
    ] {
      XCTAssertEqual(
        OwnerNotificationCenter.destination(
          in: OwnerNotificationCenter.userInfo(for: destination)),
        destination)
    }
  }
}

/// The code editors a Mac has, and the address that opens a folder or a file
/// in one of them: see `CodeEditors`.
final class CodeEditorsTests: XCTestCase {
  /// `docs/records/2026-10-24-open-in-editor-design.md`: what the type
  /// says is not text is not, whatever its bytes; the rest is what its bytes
  /// say. Text the type does not know is text.
  func testAFileIsTextByItsTypeAndThenByItsBytes() throws {
    let room = FileManager.default.temporaryDirectory
      .appendingPathComponent("saqlume-text-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: room) }
    func file(_ name: String, _ bytes: [UInt8]) -> String {
      let url = room.appendingPathComponent(name)
      FileManager.default.createFile(atPath: url.path, contents: Data(bytes))
      return url.path
    }
    let words = Array("void main() => print('привет');\n".utf8)
    // A letter of two bytes cut by the 8 KB edge.
    let long = Array(repeating: UInt8(ascii: "a"), count: 8191) + Array("я".utf8)

    XCTAssertTrue(CodeEditors.isText(atPath: file("main.dart", words)))
    XCTAssertTrue(CodeEditors.isText(atPath: file("Makefile", words)))
    XCTAssertTrue(CodeEditors.isText(atPath: file("app_ru.arb", Array("{}".utf8))))
    XCTAssertTrue(
      CodeEditors.isText(atPath: file("Info.plist", Array("<?xml version=\"1.0\"?>".utf8))))
    XCTAssertTrue(CodeEditors.isText(atPath: file("run.sh", Array("#!/bin/sh\n".utf8))))
    XCTAssertTrue(CodeEditors.isText(atPath: file("empty.txt", [])))
    XCTAssertTrue(CodeEditors.isText(atPath: file("long.txt", long)))
    XCTAssertFalse(CodeEditors.isText(atPath: file("picture.png", words)))
    XCTAssertFalse(CodeEditors.isText(atPath: file("paper.pdf", words)))
    XCTAssertFalse(CodeEditors.isText(atPath: file("box.zip", words)))
    XCTAssertFalse(CodeEditors.isText(atPath: file("blob", [0x61, 0x00, 0x62])))
    XCTAssertFalse(CodeEditors.isText(atPath: file("latin1.txt", [0x63, 0x61, 0x66, 0xE9])))
    XCTAssertFalse(CodeEditors.isText(atPath: room.path))
    XCTAssertFalse(CodeEditors.isText(atPath: room.appendingPathComponent("gone").path))
  }

  func testAnEditorIsWhatAnswersItsSchemeNamedAsTheFinderNamesIt() {
    let found = CodeEditors.installed(answering: { probe in
      switch probe.scheme {
      case "vscode": URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
      case "antigravity-ide": URL(fileURLWithPath: "/Users/u/Applications/Antigravity IDE.app")
      case "zed": URL(fileURLWithPath: "/Applications/Zed.app")
      default: nil
      }
    })

    XCTAssertEqual(
      found,
      [
        ["id": "vscode", "name": "Visual Studio Code", "app": "/Applications/Visual Studio Code.app"],
        [
          "id": "antigravity-ide", "name": "Antigravity IDE",
          "app": "/Users/u/Applications/Antigravity IDE.app",
        ],
        ["id": "zed", "name": "Zed", "app": "/Applications/Zed.app"],
      ])
  }

  func testTheBrowserIsWhatAnswersAnHttpsAddress() {
    let browser = URL(fileURLWithPath: "/Applications/Yandex.app")
    var asked: [String] = []

    let found = CodeEditors.browser(answering: { probe in
      asked.append(probe.scheme ?? "")
      return probe.scheme == "https" ? browser : nil
    })

    XCTAssertEqual(found, browser)
    XCTAssertEqual(asked, ["https"])
    XCTAssertNil(CodeEditors.browser(answering: { _ in nil }))
  }

  func testTheAddressNamesTheFileAndItsLine() {
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "vscode", path: "/Users/u/saqlume/lib/main.dart", line: 12, column: 1)?
        .absoluteString,
      "vscode://file/Users/u/saqlume/lib/main.dart:12:1")
    XCTAssertEqual(
      CodeEditors.address(scheme: "cursor", path: "/Users/u/saqlume", line: nil, column: nil)?
        .absoluteString,
      "cursor://file/Users/u/saqlume")
    XCTAssertEqual(
      CodeEditors.address(scheme: "vscode", path: "/Users/u/main.dart", line: 7, column: nil)?
        .absoluteString,
      "vscode://file/Users/u/main.dart:7")
  }

  /// «vscode всегда открывает проект в первом окне, закрывая то, что там
  /// было»: a folder asks for a window of its own, a file does not.
  func testAFolderAsksForAWindowOfItsOwn() {
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "cursor", path: "/Users/u/saqlume", line: nil, column: nil,
        isFolder: { _ in true })?.absoluteString,
      "cursor://file/Users/u/saqlume?windowId=_blank")
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "vscode", path: "/Users/u/saqlume/lib/main.dart", line: nil, column: nil,
        isFolder: { _ in false })?.absoluteString,
      "vscode://file/Users/u/saqlume/lib/main.dart")
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "vscode", path: "/Users/u/saqlume", line: 3, column: nil,
        isFolder: { _ in true })?.absoluteString,
      "vscode://file/Users/u/saqlume:3")
    let temporary = NSTemporaryDirectory()
    XCTAssertTrue(CodeEditors.isFolder(atPath: temporary))
    XCTAssertFalse(CodeEditors.isFolder(atPath: temporary + "/no such folder"))
  }

  /// Zed takes everything after `zed://file` for the path, a query too
  /// (`OpenRequest::parse` of Zed's `open_listener.rs`), and where a folder
  /// goes is its own setting `default_open_behavior` (task 92): a folder
  /// asks for no window, a file still names its line.
  func testZedIsAskedForNoWindow() {
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "zed", path: "/Users/u/saqlume", line: nil, column: nil,
        isFolder: { _ in true })?.absoluteString,
      "zed://file/Users/u/saqlume")
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "zed", path: "/Users/u/saqlume/lib/main.dart", line: 12, column: 1,
        isFolder: { _ in false })?.absoluteString,
      "zed://file/Users/u/saqlume/lib/main.dart:12:1")
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "zed", path: "/Users/u/мой проект", line: nil, column: nil,
        isFolder: { _ in true })?.absoluteString,
      "zed://file/Users/u/%D0%BC%D0%BE%D0%B9%20%D0%BF%D1%80%D0%BE%D0%B5%D0%BA%D1%82")
  }

  func testASpaceOrALetterOutsideAsciiIsEscaped() {
    XCTAssertEqual(
      CodeEditors.address(
        scheme: "vscode", path: "/Users/u/мой проект/a.dart", line: 3, column: nil)?
        .absoluteString,
      "vscode://file/Users/u/%D0%BC%D0%BE%D0%B9%20%D0%BF%D1%80%D0%BE%D0%B5%D0%BA%D1%82/a.dart:3")
  }

  func testNoAddressForWhatIsNotAPlaceInAFile() {
    XCTAssertNil(
      CodeEditors.address(scheme: "file", path: "/etc/hosts", line: nil, column: nil))
    XCTAssertNil(
      CodeEditors.address(scheme: "vscode", path: "lib/main.dart", line: nil, column: nil))
    XCTAssertNil(
      CodeEditors.address(scheme: "vscode", path: "/a.dart", line: 0, column: nil))
    XCTAssertNil(
      CodeEditors.address(scheme: "vscode", path: "/a.dart", line: 3, column: 0))
  }
}

final class MonospaceFontsTests: XCTestCase {
  /// The fonts Settings offers the console: the fixed-pitch families, each
  /// once, by name. Menlo is on every Mac; Helvetica is not fixed-pitch.
  func testOnlyFixedPitchFamiliesAreOffered() {
    let families = MonospaceFonts.installed().compactMap { $0["family"] as? String }
    XCTAssertTrue(families.contains("Menlo"))
    XCTAssertFalse(families.contains("Helvetica"))
    XCTAssertEqual(families, Array(Set(families)).sorted())
  }

  /// Each family with its upright faces, one per weight, lightest first:
  /// Menlo's regular and bold, its italics left out.
  func testAFamilyComesWithItsUprightFacesByWeight() {
    let menlo = MonospaceFonts.installed().first { $0["family"] as? String == "Menlo" }
    let faces = menlo?["faces"] as? [[String: Any]] ?? []
    XCTAssertEqual(faces.map { $0["weight"] as? Int }, [400, 700])
    XCTAssertEqual(faces.map { $0["name"] as? String }, ["Regular", "Bold"])
  }

  /// A face's weight by its style name, as CSS names them; the weight trait
  /// for a name it does not know.
  func testAFaceWeighsWhatItsNameSays() {
    XCTAssertEqual(MonospaceFonts.weight(style: "Thin", trait: -0.6), 100)
    XCTAssertEqual(MonospaceFonts.weight(style: "ExtraLight", trait: -0.4), 200)
    XCTAssertEqual(MonospaceFonts.weight(style: "Light", trait: -0.23), 300)
    XCTAssertEqual(MonospaceFonts.weight(style: "Regular", trait: 0), 400)
    XCTAssertEqual(MonospaceFonts.weight(style: "SemiBold", trait: 0.3), 600)
    XCTAssertEqual(MonospaceFonts.weight(style: "ExtraBold", trait: 0.6), 800)
    XCTAssertEqual(MonospaceFonts.weight(style: "Black", trait: 0.62), 900)
    XCTAssertEqual(MonospaceFonts.weight(style: "Retina", trait: 0.2), 500)
    XCTAssertEqual(MonospaceFonts.weight(style: "Book", trait: 0), 400)
  }
}

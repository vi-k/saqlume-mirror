import Foundation

/// A refusal the owner can act on, and the narrow exception to a deliberate rule.
///
/// Every route error reaches the panel as one word — `request_failed` — and that
/// flattening exists for a reason: an arbitrary error's text could carry a Telegram
/// token straight back over the wire, which is what
/// `testRuntimeHandlerFailureReturnsSanitizedErrorWithoutEchoingPayload` holds the
/// line on. But a helper that knows exactly why it refused and answers "could not be
/// completed" leaves the owner with nowhere to go: enabling Telegram without a token
/// said the same thing as a database that would not open.
///
/// So the exception is narrow by construction. A failure declares its own name and
/// its own sentence, both fixed literals no payload can reach, and everything that
/// does not declare them stays generic.
protocol HelperRouteFailure: Error {
    var routeFailureCode: String { get }
    var routeFailureMessage: String { get }
}

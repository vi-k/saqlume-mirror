import '../app/action_log.dart';
import 'tracker_model.dart';

/// What [change] is in the journal of the owner's actions (task 356): the
/// item's number and a word of the app's own, never a title, a tag, a
/// comment or a project. Nothing for a change no press makes: a task looked
/// at, and the holder a gone session leaves.
///
/// Every change of the tracker passes here ([TrackerBook.change]), and a new
/// kind of change does not build until it is given its word.
Act? trackerAct(TrackerChange change) => switch (change) {
  TrackerCreate() => const Act(
    OwnerAction.trackerPress,
    what: ActOf.startTracker,
  ),
  TrackerImportTodo() => const Act(
    OwnerAction.trackerPress,
    what: ActOf.importTodo,
  ),
  TrackerAddTask(:final epic) => Act(
    OwnerAction.itemAdd,
    what: ActOf.task,
    item: epic,
  ),
  TrackerAddEpic() => const Act(OwnerAction.itemAdd, what: ActOf.epic),
  TrackerNewRelease() => const Act(OwnerAction.itemAdd, what: ActOf.release),
  TrackerAddRoutine() => const Act(OwnerAction.itemAdd, what: ActOf.routine),
  TrackerEdit(:final ref, :final title, :final body) => Act(
    OwnerAction.itemEdit,
    item: ref.number,
    what: switch ((title, body)) {
      (_?, null) => ActOf.title,
      (null, _?) => ActOf.request,
      _ => ActOf.titleAndRequest,
    },
  ),
  TrackerRetitleRelease(:final number) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.title,
  ),
  TrackerRenameFolder(:final number) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.folder,
  ),
  TrackerSetTags(:final number, :final tags) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.tags,
    count: tags.length,
  ),
  // By the field's key, a word of the project's own as a type's is; set or
  // taken away. The window edits one field at a time.
  TrackerSetFields(:final number, :final fields) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.field,
    toField: fields.length == 1 ? fields.keys.single : null,
    count: fields.length == 1 ? null : fields.length,
    on: fields.values.any((value) => value != null),
  ),
  TrackerSetType(:final number, :final type) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.type,
    toType: type,
  ),
  TrackerSetMode(:final number, :final mode) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.mode,
    to: mode,
  ),
  TrackerSetWaits(:final number, :final waits) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.waits,
    count: waits.length,
  ),
  TrackerSetFoundIn(:final number, :final release) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.foundIn,
    on: release != null,
  ),
  TrackerEditEntry(:final ref) => Act(
    OwnerAction.itemEdit,
    item: ref.number,
    what: ActOf.entry,
  ),
  TrackerDeleteEntry(:final ref) => Act(
    OwnerAction.itemEdit,
    item: ref.number,
    what: ActOf.entry,
    on: false,
  ),
  TrackerDeleteFile(:final ref, :final name) => Act(
    OwnerAction.itemEdit,
    item: ref.number,
    what: ActOf.file,
    on: false,
    file: name,
  ),
  TrackerComment(:final ref, :final images, :final files) => Act(
    OwnerAction.itemNote,
    item: ref.number,
    count: images.length + files.length,
  ),
  TrackerLineComments(:final number, :final comments) => Act(
    OwnerAction.itemNote,
    item: number,
    what: ActOf.lineComment,
    count: comments.length,
  ),
  TrackerCloseLineComment(:final number, :final closed) => Act(
    OwnerAction.itemEdit,
    item: number,
    what: ActOf.lineComment,
    on: closed,
  ),
  TrackerSetStatus(:final number, :final status) => Act(
    OwnerAction.itemStatus,
    item: number,
    to: status,
  ),
  TrackerReopen(:final ref) => Act(
    OwnerAction.itemStatus,
    item: ref.number,
    what: ActOf.archive,
    to: TrackerStatus.open,
  ),
  TrackerAcceptStage(:final number, :final skip) => Act(
    OwnerAction.itemStage,
    item: number,
    what: skip == null ? ActOf.accept : ActOf.acceptSkip,
  ),
  TrackerReturnToStage(:final number) => Act(
    OwnerAction.itemStage,
    item: number,
    what: ActOf.sendBack,
  ),
  TrackerStageLimitPress(:final number, :final action) => Act(
    OwnerAction.itemStage,
    item: number,
    what: ActOf.limit,
    to: action,
  ),
  TrackerMoveToRelease(:final number, :final release) => Act(
    OwnerAction.itemMove,
    item: number,
    what: ActOf.release,
    on: release != null,
  ),
  TrackerPlace(:final number, :final epic) => Act(
    OwnerAction.itemMove,
    item: number,
    what: ActOf.epic,
    on: epic != null,
  ),
  TrackerRemove(:final ref, :final withTasks) => Act(
    OwnerAction.itemDelete,
    item: ref.number,
    on: withTasks,
  ),
  TrackerForget(:final ref, :final withTasks) => Act(
    OwnerAction.itemDelete,
    item: ref.number,
    what: ActOf.archive,
    on: withTasks,
  ),
  TrackerLetGo(:final epic) => Act(
    OwnerAction.itemSession,
    item: epic,
    what: ActOf.letGo,
  ),
  TrackerDecideOffer(:final number, :final decision) => Act(
    OwnerAction.offerAnswer,
    item: number,
    what: ActOf.finding,
    to: decision,
  ),
  TrackerDecideEdit(:final ref, :final decision) => Act(
    OwnerAction.offerAnswer,
    item: ref.number,
    what: ActOf.edit,
    to: decision,
  ),
  TrackerAnswerQuestion(:final number, :final option) => Act(
    OwnerAction.itemAnswer,
    item: number,
    option: option,
  ),
  TrackerRoutineSettings() => Act(
    OwnerAction.routinePress,
    what: ActOf.settings,
  ),
  TrackerRoutineNextOnce() => Act(
    OwnerAction.routinePress,
    what: ActOf.nextOnce,
  ),
  TrackerRoutineOnceAt() => Act(OwnerAction.routinePress, what: ActOf.onceAt),
  TrackerRoutinePause() => Act(
    OwnerAction.routinePress,
    what: ActOf.pause,
    on: true,
  ),
  TrackerRoutineResume() => Act(
    OwnerAction.routinePress,
    what: ActOf.pause,
    on: false,
  ),
  TrackerRoutineClose(:final status) => Act(
    OwnerAction.routinePress,
    what: ActOf.close,
    to: status,
  ),
  TrackerLookedAt() || TrackerReleaseHolder() => null,
};

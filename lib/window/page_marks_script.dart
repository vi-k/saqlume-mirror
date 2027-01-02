import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import '../marks/mark_mode.dart' show PageSpot;

/// What a page is told about the remarks on it (task 647).
typedef PageMarks = ({
  /// Whether a press in the page chooses a place.
  bool on,

  /// Whether the pointer is over the page, not over the remark's field,
  /// which the Mac's page does not know of: a place under it is framed.
  bool hover,

  /// The remarks already made, each on its element or a part of it.
  List<({int number, String selector, String? trace, Rect? part})> marks,

  /// The element of the remark being written, as the page named it.
  ({String id, String? selector, String? trace, Rect? part})? chosen,
});

/// How many pictures of an element a frame's page names.
const pageMostPictures = 200;

/// Where a stamp's squares stand, 6 points each, in a row from the page's
/// upper left corner ([pageStampScript]).
const pageStampSquare = 6.0;
const pageStampSquares = 16;

/// The script that puts [marks] on a page, whole each time: a page loaded
/// anew needs no more than the same again. What the page answers carries
/// [token], which a script of its own does not know; the frames are of
/// [colour], a colour of CSS.
String pageMarksScript(
  PageMarks marks, {
  required String token,
  required String colour,
}) {
  final state = jsonEncode({
    'on': marks.on,
    'hover': marks.hover,
    'marks': [
      for (final (:number, :selector, :trace, :part) in marks.marks)
        {
          'number': number,
          'selector': selector,
          'trace': trace,
          'part': _sides(part),
        },
    ],
    'chosen': switch (marks.chosen) {
      (:final id, :final selector, :final trace, :final part) => {
        'id': id,
        'selector': selector,
        'trace': trace,
        'part': _sides(part),
      },
      null => null,
    },
  });
  return '($_script)(${jsonEncode(token)}, ${jsonEncode(colour)});\n'
      'globalThis.saqlumeMarks.state($state);';
}

/// A part as the script has it: its sides, not its size, which a [Rect]
/// would give back another by a hair.
List<double>? _sides(Rect? part) => switch (part) {
  final part? => [part.left, part.top, part.right, part.bottom],
  null => null,
};

/// The steps of a shot: [pageStampScript] scrolls the chosen element into
/// view and puts a stamp of black and white [squares], true white, over the
/// page; [pageHideScript] takes the stamp and the frames off, in one frame,
/// and the page says where the element is; [pageShowScript] puts them back.
/// A shot without the stamp is thus one without the frames: no other word
/// of the page says which of its frames is on the screen (seen on the
/// stand, 2027-01-02).
String pageStampScript(String id, List<bool> squares) =>
    'globalThis.saqlumeMarks?.stamp(${jsonEncode(id)}, '
    '${jsonEncode(squares)});';
String pageHideScript(String id) =>
    'globalThis.saqlumeMarks?.hide(${jsonEncode(id)});';
String pageShowScript(String id) =>
    'globalThis.saqlumeMarks?.show(${jsonEncode(id)});';

/// A place in a page's view, and the view's size, in the page's points.
typedef PagePlace = ({Rect rect, Size view});

/// What a page's script said.
@immutable
sealed class PageMarksSaid {
  const PageMarksSaid();

  /// [line] as the page's side gives it; null for anything not said by the
  /// script of [token]. A page is anyone's: nothing of it is taken on trust.
  static PageMarksSaid? of(String line, String token) {
    final Object? said;
    try {
      said = jsonDecode(line);
    } on FormatException {
      return null;
    }
    if (said is! Map) return null;
    if (said['kind'] == 'ready') return const PageMarksReady();
    if (said['token'] != token) return null;
    String? words(String name, int most) => switch (said) {
      {'id': _} when said[name] is String =>
        (said[name] as String).length > most ? null : said[name] as String,
      _ => null,
    };
    final place = switch ((_rect(said['rect']), _size(said['view']))) {
      (final rect?, final view?) => (rect: rect, view: view),
      _ => null,
    };
    return switch (said) {
      {'kind': 'esc'} => const PageMarksEsc(),
      {'kind': 'chosen', 'id': final String id} when place != null =>
        PageMarksChosen(
          PageSpot(
            id: id,
            selector: words('selector', 4000),
            trace: words('trace', 64),
            part: switch (_numbers(said['part'], 4)) {
              [final left, final top, final right, final bottom]
                  when right > left && bottom > top =>
                Rect.fromLTRB(left, top, right, bottom),
              _ => null,
            },
            pictures: switch (said['pictures']) {
              final List<Object?> all => List.unmodifiable(
                all
                    .whereType<String>()
                    .where((one) => one.length <= 4000)
                    .take(pageMostPictures),
              ),
              _ => const [],
            },
            element: words('element', 400) ?? '',
            said: words('said', 400) ?? '',
          ),
          place,
        ),
      {'kind': 'place', 'id': final String id} => PageMarksPlace(id, place),
      {'kind': 'stamped', 'id': final String id} => PageMarksStamped(id),
      {'kind': 'hidden', 'id': final String id} => PageMarksHidden(id, place),
      _ => null,
    };
  }

  static List<double>? _numbers(Object? said, int count) =>
      said is List &&
          said.length == count &&
          said.every((one) => one is num && one.isFinite)
      ? [for (final one in said) (one as num).toDouble()]
      : null;

  static Rect? _rect(Object? said) => switch (_numbers(said, 4)) {
    [final left, final top, final width, final height]
        when width > 0 && height > 0 =>
      Rect.fromLTWH(left, top, width, height),
    _ => null,
  };

  static Size? _size(Object? said) => switch (_numbers(said, 2)) {
    [final width, final height] when width > 0 && height > 0 => Size(
      width,
      height,
    ),
    _ => null,
  };
}

/// A page has its elements, loaded for the first time or anew: it knows of
/// no remarks.
final class PageMarksReady extends PageMarksSaid {
  const PageMarksReady();
}

/// Escape, pressed in the page while the remarks are on.
final class PageMarksEsc extends PageMarksSaid {
  const PageMarksEsc();
}

/// A press chose an element, or a frame drawn a part of one, at [place].
final class PageMarksChosen extends PageMarksSaid {
  const PageMarksChosen(this.spot, this.place);

  final PageSpot spot;
  final PagePlace place;
}

/// Where the chosen element [id] is now; null once it is no more.
final class PageMarksPlace extends PageMarksSaid {
  const PageMarksPlace(this.id, this.place);

  final String id;
  final PagePlace? place;
}

/// The stamp of the shot [id] is on the page.
final class PageMarksStamped extends PageMarksSaid {
  const PageMarksStamped(this.id);

  final String id;
}

/// The stamp of the shot [id] and the frames are off it; [place] is what is
/// seen of the chosen element, null where nothing is.
final class PageMarksHidden extends PageMarksSaid {
  const PageMarksHidden(this.id, this.place);

  final String id;
  final PagePlace? place;
}

/// The script itself, for both engines, in a world of its own.
///
/// It says, by the Mac's message handler or a line of the console:
/// - `chosen`: `id`, `selector`, `trace`, `element`, `said`, `rect`, and for
///   a frame drawn the `part` of the element ([PageSpot.part]) and the
///   `pictures` it shows ([PageSpot.pictures]);
/// - `place`: `id` and `rect`, where the chosen element is now, or null
///   once it has been no more for a second: a page may make it anew;
/// - `esc`: Escape, pressed while the remarks are on;
/// - `stamped`, `hidden`: the steps of a shot, `hidden` with the `rect` of
///   what is seen of the element.
///
/// Every rect is `[left, top, width, height]` in the page's points from the
/// view's corner, and goes with the `view`'s size.
const _script = r'''
(token, colour) => {
  if (globalThis.saqlumeMarks?.token === token) return;
  globalThis.saqlumeMarks?.end();

  const tell = (said) => {
    const line = JSON.stringify({
      ...said, token, ...('rect' in said && {view: [innerWidth, innerHeight]})});
    const handler = globalThis.webkit?.messageHandlers?.saqlumeMarks;
    if (handler) handler.postMessage(line);
    else console.info('saqlume-marks:' + line);
  };

  // The shield over the page, its frames in a closed tree of its own: the
  // page's styles do not reach them, nor its scripts.
  const host = document.createElement('saqlume-marks');
  host.setAttribute('popover', 'manual');
  const css = (node, style) => {
    for (const [name, value] of Object.entries(style)) {
      node.style.setProperty(name, value, 'important');
    }
    return node;
  };
  css(host, {
    all: 'initial', display: 'block', position: 'fixed', inset: '0',
    width: '100vw', height: '100vh', 'max-width': 'none',
    'max-height': 'none', margin: '0', padding: '0', border: '0',
    background: 'transparent', overflow: 'hidden', 'z-index': '2147483647',
    cursor: 'crosshair',
  });
  const tree = host.attachShadow({mode: 'closed'});
  const layer = css(document.createElement('div'), {
    position: 'absolute', inset: '0', 'pointer-events': 'none',
  });
  tree.append(layer);

  const out = 3;
  const framed = (fill) => {
    const box = css(document.createElement('div'), {
      position: 'absolute', display: 'none', 'box-sizing': 'border-box',
      border: `2px solid ${colour}`, 'border-radius': '4px',
      'box-shadow': '0 0 0 1px #fff, inset 0 0 0 1px #fff',
    });
    if (fill) {
      const inside = css(document.createElement('div'), {
        position: 'absolute', inset: '0', background: colour, opacity: '0.12',
      });
      box.append(inside);
    }
    layer.append(box);
    return box;
  };
  const at = (node, rect) => {
    if (!rect) return css(node, {display: 'none'});
    return css(node, {
      display: 'block', left: `${rect.left}px`, top: `${rect.top}px`,
      width: `${rect.right - rect.left}px`,
      height: `${rect.bottom - rect.top}px`,
    });
  };
  const around = (rect) => rect && {
    left: rect.left - out, top: rect.top - out,
    right: rect.right + out, bottom: rect.bottom + out,
  };

  const hovered = framed(true);
  const picked = framed(true);
  const drawn = framed(true);
  const stampBox = css(document.createElement('div'), {
    position: 'absolute', left: '0', top: '0', display: 'none',
  });

  let state = {on: false, hover: true, marks: [], chosen: null};
  let chosen = null;
  // The one chosen last, the window's word of it still to come.
  let latest = null;
  let frames = [];
  let pointer = null;
  let shooting = null;
  let count = 0;
  // A press held on: where it began and the frame it draws so far; and
  // whether it drew one, for the click after it to choose nothing.
  let drag = null;
  let drew = false;

  const meet = (a, b) => {
    const rect = {
      left: Math.max(a.left, b.left), top: Math.max(a.top, b.top),
      right: Math.min(a.right, b.right), bottom: Math.min(a.bottom, b.bottom),
    };
    return rect.right > rect.left && rect.bottom > rect.top ? rect : null;
  };

  const view = () => ({left: 0, top: 0, right: innerWidth, bottom: innerHeight});

  // Whether an element cuts what it holds at its own edges. The body's own
  // overflow is the view's, unless the page has both.
  const cuts = (element) => {
    if (element === document.documentElement) return false;
    const style = getComputedStyle(element);
    return (style.overflowX !== 'visible' || style.overflowY !== 'visible') &&
      (element !== document.body ||
        getComputedStyle(document.documentElement).overflowY !== 'visible');
  };

  const pictures = 'img, svg, canvas, video';

  // An element's place, or its part's: of a picture in shares of its sides,
  // as it is shown larger and smaller; of any other in points from the
  // corner of what it holds, so that the page grown longer below moves
  // nothing, and what scrolls in it takes the part along.
  const whole = (element, part) => {
    const box = element.getBoundingClientRect();
    if (!part) return box;
    const shares = element.matches(pictures);
    const inner = !shares && cuts(element);
    const left = inner ? box.left + element.clientLeft - element.scrollLeft : box.left;
    const top = inner ? box.top + element.clientTop - element.scrollTop : box.top;
    const wide = shares ? box.width : 1, high = shares ? box.height : 1;
    return {
      left: left + part[0] * wide, top: top + part[1] * high,
      right: left + part[2] * wide, bottom: top + part[3] * high,
    };
  };

  // What is seen of an element, or of its part, past the edges of whatever
  // scrolls around it; null when it is scrolled away or takes no place.
  const seen = (element, part) => {
    let rect = whole(element, part);
    if (rect.right <= rect.left || rect.bottom <= rect.top) return null;
    if (element.checkVisibility?.({visibilityProperty: true}) === false) return null;
    if (part && cuts(element)) {
      rect = meet(rect, element.getBoundingClientRect());
      if (!rect) return null;
    }
    let position = getComputedStyle(element).position;
    for (let over = element.parentElement;
        over && over !== document.body && over !== document.documentElement;
        over = over.parentElement) {
      if (position === 'fixed') break;
      const style = getComputedStyle(over);
      if (position === 'absolute' && style.position === 'static') continue;
      if (style.overflowX !== 'visible' || style.overflowY !== 'visible') {
        rect = meet(rect, over.getBoundingClientRect());
        if (!rect) return null;
      }
      position = style.position;
    }
    return rect;
  };

  const flat = (rect) =>
    rect && [rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top];

  const words = (text) => (text ?? '').replace(/\s+/g, ' ').trim();

  // A print of an element's name, its text and its parent's: a selector
  // that counts neighbours names another once one of them is gone. A part
  // is of what the element shows, so its pictures count as well: drawn anew,
  // they have no frame.
  const imagesOf = (element) => [element, ...element.querySelectorAll('img')]
    .filter((one) => one.localName === 'img');
  const shownIn = (element) => imagesOf(element)
    .map((one) => one.getAttribute('src') ?? '')
    .map((one) => `${one.length}:${one.slice(-256)}`);
  const traceOf = (element, part) => {
    const shown = part ? shownIn(element) : [];
    const text = [
      element.localName, words(element.textContent),
      words(element.parentElement?.textContent), ...shown,
    ].join('\n');
    let a = 0xdeadbeef, b = 0x41c6ce57;
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      a = Math.imul(a ^ code, 2654435761);
      b = Math.imul(b ^ code, 1597334677);
    }
    a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
    b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
    return (b >>> 0).toString(16).padStart(8, '0') +
      (a >>> 0).toString(16).padStart(8, '0');
  };

  const byId = (element) => {
    if (!element.id) return null;
    const selector = '#' + CSS.escape(element.id);
    return document.querySelectorAll(selector).length === 1 ? selector : null;
  };

  // The shortest way to an element that the page finds it by: its own id,
  // else the path from the nearest one over it.
  const selectorOf = (element) => {
    const own = byId(element);
    if (own) return {selector: own, trace: null};
    const path = [];
    for (let one = element; one; one = one.parentElement) {
      const id = one === element ? null : byId(one);
      if (id) {
        path.unshift(id);
        break;
      }
      const name = CSS.escape(one.localName);
      if (!one.parentElement) {
        path.unshift(name);
        break;
      }
      const kin = [...one.parentElement.children]
        .filter((other) => other.localName === one.localName);
      path.unshift(kin.length === 1
        ? name : `${name}:nth-of-type(${kin.indexOf(one) + 1})`);
    }
    const selector = path.join(' > ');
    let found = null;
    try { found = document.querySelector(selector); } catch (_) {}
    return found === element
      ? {selector, trace: traceOf(element)} : {selector: null, trace: null};
  };

  const find = ({selector, trace, part}) => {
    if (!selector) return null;
    let found = null;
    try { found = document.querySelector(selector); } catch (_) {}
    return found && (!trace || traceOf(found, part) === trace) ? found : null;
  };

  // The element of a remark: the one it had while that is in the page, else
  // looked for again, twice a second at most.
  const elementOf = (held) => {
    if (held.element?.isConnected) return redrawn(held) ? null : held.element;
    const now = performance.now();
    if (held.looked !== undefined && now - held.looked < 500) return null;
    held.looked = now;
    held.element = find(held);
    if (held.element && held.part) held.shown = `${shownIn(held.element)}`;
    return held.element;
  };

  // Whether an element shows other pictures than the frame on it was drawn
  // over: a page may change them as it lives. The one being written of stays.
  const redrawn = (held) => {
    if (!held.part || held === chosen) return false;
    const now = performance.now();
    if (held.compared === undefined || now - held.compared >= 400) {
      held.compared = now;
      held.other = `${shownIn(held.element)}` !== held.shown;
    }
    return held.other;
  };

  const nameOf = (element) => {
    const id = element.id && !/\s/.test(element.id) ? '#' + element.id : '';
    const classes = id ? [] : [...element.classList].slice(0, 2);
    return element.localName + id + classes.map((one) => '.' + one).join('');
  };

  const saidOf = (element) => words(
    element.innerText || element.getAttribute('aria-label') ||
    element.getAttribute('alt') || element.getAttribute('placeholder') ||
    (typeof element.value === 'string' && element.type !== 'password'
      ? element.value : '') || element.getAttribute('title'),
  ).slice(0, 400);

  // The element under a point, through the shield: one turned off too.
  const under = (x, y) =>
    document.elementsFromPoint(x, y).find((one) => one !== host) ?? null;

  // The words that stand in a place of an element, each by itself: a text of
  // many lines is one node. A word only touched at its edge is not one of
  // them.
  const saidIn = (element, rect) => {
    const texts = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    const stands = (share) => [...range.getClientRects()].some((line) => {
      const middle = (line.top + line.bottom) / 2;
      const across = Math.min(line.right, rect.right) - Math.max(line.left, rect.left);
      return middle > rect.top && middle < rect.bottom && across > 0 &&
        across >= share * Math.min(line.right - line.left, rect.right - rect.left);
    });
    let text = '';
    for (let one = texts.nextNode(); one && text.length < 400; one = texts.nextNode()) {
      if (!one.data.trim()) continue;
      range.selectNodeContents(one);
      if (!stands(0) || one.parentElement?.checkVisibility?.(
          {visibilityProperty: true}) === false) continue;
      // A run with no spaces goes by pieces: a language may have none.
      let end = -1;
      for (const {0: word, index} of one.data.matchAll(/\S{1,24}/gu)) {
        range.setStart(one, index);
        range.setEnd(one, index + word.length);
        if (!stands(0.25)) continue;
        text += (end === index ? '' : ' ') + word;
        end = index + word.length;
        if (text.length >= 400) break;
      }
    }
    return words(text).slice(0, 400);
  };

  // The smallest element a place is whole in, which it goes with. Of a
  // drawing the whole of it, not a shape; and a picture that has the place,
  // where no words do: a page may keep the pointer off its pictures.
  const holderOf = (rect) => {
    const holds = (element) => {
      const box = seen(element);
      return box && box.left <= rect.left + 1 && box.top <= rect.top + 1 &&
        box.right >= rect.right - 1 && box.bottom >= rect.bottom - 1;
    };
    let one = under((rect.left + rect.right) / 2, (rect.top + rect.bottom) / 2);
    while (one && !holds(one)) one = one.parentElement;
    while (one?.ownerSVGElement) one = one.ownerSVGElement;
    one ??= document.documentElement;
    if (one.matches(pictures) || saidIn(one, rect)) return one;
    return [...one.querySelectorAll(pictures)]
      .filter((picture) => !picture.ownerSVGElement && holds(picture)).at(-1) ?? one;
  };

  const onTop = () =>
    document.elementFromPoint(innerWidth / 2, innerHeight / 2) === host;

  // Stands over the page's own dialogs and menus. A modal dialog takes the
  // presses from all that is outside it, and a menu closes at a press
  // outside it: with one of them open, the shield stands inside.
  let seated = 0;
  const seat = () => {
    seated = performance.now();
    const into = (over) => {
      try {
        if (host.parentNode !== over) over.append(host);
        else host.hidePopover?.();
        host.showPopover?.();
      } catch (_) {}
    };
    if (state.on) {
      for (const open of [':modal', ':popover-open']) {
        let over = [];
        try { over = [...document.querySelectorAll(open)].reverse(); } catch (_) {}
        for (const one of over) {
          if (one === host) continue;
          into(one);
          if (onTop()) return;
        }
      }
    }
    into(document.documentElement);
  };
  const seatSoon = () => {
    if (performance.now() - seated > 250) seat();
  };

  const showing = () => state.on || state.marks.length > 0;

  // A number's place clear of those taken: on to the right, and with no room
  // there below; over them where there is none at all.
  const clear = (box, taken) => {
    const wide = box.right - box.left, high = box.bottom - box.top;
    for (let top = box.top; top === box.top || top + high < innerHeight; top += high + 3) {
      let left = box.left;
      while (left === box.left || left + wide < innerWidth) {
        const there = taken.find((one) =>
          left < one.right + 2 && left + wide > one.left - 2 &&
          top < one.bottom + 2 && top + high > one.top - 2);
        if (!there) return {left, top, right: left + wide, bottom: top + high};
        left = there.right + 3;
      }
    }
    return box;
  };

  let lastPlace = '';
  const lay = () => {
    if (host.getClientRects().length === 0) seatSoon();
    const taken = [];
    for (const frame of frames) {
      const element = elementOf(frame);
      const rect = element && seen(element, frame.part);
      const inView = rect && meet(rect, view());
      at(frame.box, inView && around(rect));
      if (!inView) {
        at(frame.badge, null);
        continue;
      }
      const wide = Math.max(18, frame.badge.textContent.length * 8 + 9);
      const kept = (place, length, room) =>
        Math.min(Math.max(1, place), Math.max(1, room - length - 1));
      const left = kept(rect.left - out - 5.4, wide, innerWidth);
      const top = kept(rect.top - out - 12.6, 18, innerHeight);
      const box = clear({left, top, right: left + wide, bottom: top + 18}, taken);
      taken.push(box);
      at(frame.badge, box);
    }
    if (chosen) {
      const element = elementOf(chosen);
      const rect = element && seen(element, chosen.part);
      at(picked, rect && !drag?.rect && around(rect));
      const box = element && whole(element, chosen.part);
      const place = flat(rect ??
        (box?.right > box?.left && box.bottom > box.top ? box : null));
      const line = JSON.stringify(place);
      const now = performance.now();
      if (place) chosen.missed = undefined;
      else chosen.missed ??= now;
      if (line !== lastPlace && (place || now - chosen.missed > 1000)) {
        lastPlace = line;
        tell({kind: 'place', id: chosen.id, rect: place});
      }
    } else {
      at(picked, null);
    }
    at(drawn, drag?.rect && around(drag.rect));
    const over = state.on && state.hover && pointer && !shooting && !drag?.rect
      ? under(pointer.x, pointer.y) : null;
    const rect = over && (chosen?.part || over !== chosen?.element) ? seen(over) : null;
    at(hovered, rect && around(rect));
  };

  // On each frame while a place is being chosen; else as the page scrolls
  // and twice a second, which costs a page left open nothing.
  let frameDue = 0, timer = 0;
  const again = () => {
    cancelAnimationFrame(frameDue);
    clearTimeout(timer);
    if (!showing()) return;
    if (state.on) frameDue = requestAnimationFrame(tick);
    else timer = setTimeout(tick, 500);
  };
  const tick = () => {
    lay();
    again();
  };

  const take = (event) => {
    event.preventDefault();
    event.stopImmediatePropagation();
  };

  const pick = (held, said) => {
    const rect = seen(held.element, held.part);
    if (!rect) return;
    const id = `${Date.now().toString(36)}-${++count}`;
    chosen = latest = {id, ...held};
    lastPlace = JSON.stringify(flat(rect));
    tell({
      kind: 'chosen', id, selector: held.selector, trace: held.trace,
      part: held.part, pictures: held.pictures, element: nameOf(held.element), said, rect: flat(rect),
    });
    lay();
  };

  const choose = (event) => {
    const element = under(event.clientX, event.clientY);
    if (!element || shooting) return;
    pick({element, ...selectorOf(element)}, saidOf(element));
  };

  // What a press held on to a point frames: what is inside the line drawn,
  // cut by the view; null while it goes too little way to be a frame.
  const frameTo = (x, y) => {
    if (Math.max(Math.abs(x - drag.x), Math.abs(y - drag.y)) < 8) return null;
    const thinnest = 8 + out * 2;
    const along = (from, to, room) => {
      let start = Math.max(0, Math.min(from, to));
      let end = Math.min(room, Math.max(from, to));
      if (end - start < thinnest) {
        const middle = (start + end - thinnest) / 2;
        start = Math.max(0, Math.min(middle, room - thinnest));
        end = start + thinnest;
      }
      return [start + out, end - out];
    };
    // Not under the page's scroll bars.
    const page = document.scrollingElement;
    const [left, right] = along(drag.x, x, Math.min(innerWidth, page?.clientWidth || innerWidth));
    const [top, bottom] = along(drag.y, y, Math.min(innerHeight, page?.clientHeight || innerHeight));
    return {left, top, right, bottom};
  };

  const chooseIn = (rect) => {
    if (shooting) return;
    const element = holderOf(rect);
    // In what the element's parts are counted in, seen from a part of one.
    const unit = whole(element, [0, 0, 1, 1]);
    const wide = unit.right - unit.left, high = unit.bottom - unit.top;
    const part = [
      (rect.left - unit.left) / wide, (rect.top - unit.top) / high,
      (rect.right - unit.left) / wide, (rect.bottom - unit.top) / high,
    ];
    const {selector} = selectorOf(element);
    const trace = selector && traceOf(element, part);
    const pictures = [...new Set(imagesOf(element)
      .map((one) => one.currentSrc || one.src)
      .filter((one) => one.startsWith('file:')))];
    pick({element, selector, trace, part, pictures, shown: `${shownIn(element)}`},
      saidIn(element, rect) || words(element.getAttribute('alt')));
  };

  const draw = (event) => {
    if (event.type === 'pointerdown') {
      if (event.button !== 0 || shooting || drag && drag.id !== event.pointerId) return;
      drew = false;
      drag = {id: event.pointerId, x: event.clientX, y: event.clientY, rect: null};
      // Past the edge of the page too.
      try { host.setPointerCapture(event.pointerId); } catch (_) {}
      return;
    }
    if (drag?.id !== event.pointerId) return;
    if (event.type === 'pointercancel' ||
        event.type === 'pointermove' && event.buttons === 0) {
      drag = null;
      return;
    }
    drag.rect = frameTo(event.clientX, event.clientY);
    if (event.type !== 'pointerup') return;
    const {rect} = drag;
    drag = null;
    if (!rect) return;
    drew = true;
    chooseIn(rect);
  };

  const pressed = (event) => {
    if (!state.on) return;
    take(event);
    if (event.target !== host) seatSoon();
    if (event.type === 'pointermove' || event.type === 'mousemove') {
      pointer = {x: event.clientX, y: event.clientY};
    }
    if (['pointerdown', 'pointermove', 'pointerup', 'pointercancel']
        .includes(event.type)) draw(event);
    if (event.type !== 'click' || event.button !== 0) return;
    if (drew) drew = false;
    else choose(event);
  };

  const left = (event) => {
    if (event.relatedTarget === null) pointer = null;
  };

  const wheel = (event) => {
    if (!state.on || event.ctrlKey) return;
    event.stopImmediatePropagation();
    if (shooting || drag) {
      event.preventDefault();
      return;
    }
    const by = event.deltaMode === 1 ? 16
      : event.deltaMode === 2 ? innerHeight : 1;
    const x = event.deltaX * by, y = event.deltaY * by;
    const goes = (way, how, from, size, whole) =>
      way !== 0 && /auto|scroll/.test(how) &&
      (way < 0 ? from > 0 : from + size < whole - 1);
    for (let one = under(event.clientX, event.clientY);
        one && one !== document.documentElement; one = one.parentElement) {
      const style = getComputedStyle(one);
      // The body's own overflow is the view's, unless the page has both.
      if (one === document.body &&
          getComputedStyle(document.documentElement).overflowY === 'visible') break;
      if (goes(x, style.overflowX, one.scrollLeft, one.clientWidth, one.scrollWidth) ||
          goes(y, style.overflowY, one.scrollTop, one.clientHeight, one.scrollHeight)) {
        event.preventDefault();
        one.scrollBy({left: x, top: y, behavior: 'instant'});
        return;
      }
    }
  };

  // One thing a press: held on, it goes neither to the window nor the page.
  let held = false;
  const key = (event) => {
    if (event.key !== 'Escape') return;
    if (event.type === 'keyup') {
      held = false;
      return;
    }
    if (held && event.repeat) return take(event);
    held = false;
    if (!state.on || event.isComposing || event.ctrlKey || event.altKey ||
        event.shiftKey || event.metaKey) return;
    take(event);
    if (event.repeat) return;
    held = true;
    // The frame being drawn goes first.
    if (drag) {
      drag = null;
      drew = true;
      return;
    }
    tell({kind: 'esc'});
  };

  const scrolled = () => {
    if (showing() && !state.on) lay();
  };

  const heard = [
    ...['pointerdown', 'pointerup', 'pointermove', 'pointercancel',
      'pointerover', 'mousedown',
      'mouseup', 'mousemove', 'mouseover', 'click', 'dblclick', 'auxclick',
      'contextmenu'].map((name) => [name, pressed]),
    ['mouseout', left], ['wheel', wheel], ['keydown', key], ['keyup', key],
    ['scroll', scrolled], ['resize', scrolled],
  ];
  const options = {capture: true, passive: false};
  for (const [name, listener] of heard) addEventListener(name, listener, options);

  // Scrolls a part of an element into view, by the shortest way: what
  // scrolls in the page first, then the page, as much around the part as a
  // shot takes.
  const reveal = (element, part) => {
    const way = (from, to, start, end) =>
      from < start ? from - start : to > end ? Math.min(to - end, from - start) : 0;
    const into = (scrolled, box) => {
      const rect = whole(element, part);
      const left = way(rect.left, rect.right, box.left, box.right);
      const top = way(rect.top, rect.bottom, box.top, box.bottom);
      if (left || top) scrolled.scrollBy({left, top, behavior: 'instant'});
    };
    for (let one = element; one; one = one.parentElement) {
      if (cuts(one)) into(one, one.getBoundingClientRect());
    }
    const rect = whole(element, part);
    const spare = (room, size) => Math.max(0, Math.min(160, (room - size) / 2));
    const x = spare(innerWidth, rect.right - rect.left);
    const y = spare(innerHeight, rect.bottom - rect.top);
    into(globalThis, {left: x, top: y, right: innerWidth - x, bottom: innerHeight - y});
  };

  let back = 0;
  const show = (id) => {
    if (shooting !== id) return;
    shooting = null;
    clearTimeout(back);
    css(stampBox, {display: 'none'});
    css(layer, {display: 'block'});
  };

  globalThis.saqlumeMarks = {
    token,

    state(next) {
      const was = state;
      state = next;
      const same = (a, b) => a.selector === b.selector && a.trace === b.trace &&
        JSON.stringify(a.part ?? null) === JSON.stringify(b.part ?? null);
      const old = frames;
      frames = next.marks.map((mark) => {
        const kept = old.find((one) => one.number === mark.number && same(one, mark));
        if (kept) return kept;
        const box = framed(false);
        const badge = css(document.createElement('div'), {
          position: 'absolute', 'box-sizing': 'border-box', color: '#fff',
          background: colour, 'border-radius': '9px',
          'box-shadow': '0 0 0 1px #fff',
          font: '700 12px/18px system-ui, sans-serif', 'text-align': 'center',
        });
        badge.textContent = `${mark.number}`;
        layer.append(badge);
        // The element just chosen is the one, without a look for it.
        const {element, shown} = chosen && same(chosen, mark) ? chosen : {element: null};
        return {...mark, element, shown, box, badge};
      });
      for (const one of old) {
        if (frames.includes(one)) continue;
        one.box.remove();
        one.badge.remove();
      }
      if (!next.chosen) {
        chosen = null;
      } else if (latest?.id === next.chosen.id) {
        chosen = latest;
      } else if (chosen?.id !== next.chosen.id) {
        chosen = {...next.chosen, element: null};
      }
      // The window asks anew: a view of it made since knows no place.
      lastPlace = '';
      css(host, {'pointer-events': next.on ? 'auto' : 'none'});
      if (!next.on) pointer = drag = null;
      if (!showing()) {
        host.remove();
      } else if (!host.isConnected || was.on !== next.on) {
        seat();
      }
      if (showing()) lay();
      again();
    },

    stamp(id, squares) {
      shooting = id;
      clearTimeout(back);
      // A window that forgot the page leaves it no stamp.
      back = setTimeout(() => show(id), 10000);
      const element = chosen && elementOf(chosen);
      if (element) {
        const box = whole(element, chosen.part);
        const wide = box.right - box.left, high = box.bottom - box.top;
        const now = seen(element, chosen.part);
        const all = now && meet(now, view());
        if (!all || (all.right - all.left < wide - 1 ||
            all.bottom - all.top < high - 1) &&
            wide <= innerWidth && high <= innerHeight) {
          if (chosen.part) reveal(element, chosen.part);
          else element.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
        }
      }
      stampBox.replaceChildren(...squares.map((white, index) =>
        css(document.createElement('div'), {
          position: 'absolute', left: `${index * 6}px`, top: '0',
          width: '6px', height: '6px', background: white ? '#fff' : '#000',
        })));
      layer.append(stampBox);
      css(stampBox, {display: 'block'});
      css(layer, {display: 'block'});
      lay();
      tell({kind: 'stamped', id});
    },

    hide(id) {
      if (shooting !== id) return;
      css(layer, {display: 'none'});
      const element = chosen && elementOf(chosen);
      const rect = element && seen(element, chosen.part);
      tell({
        kind: 'hidden', id, rect: flat(rect && meet(rect, view())),
      });
    },

    show,

    end() {
      for (const [name, listener] of heard) removeEventListener(name, listener, options);
      cancelAnimationFrame(frameDue);
      clearTimeout(timer);
      clearTimeout(back);
      host.remove();
    },
  };
}
''';

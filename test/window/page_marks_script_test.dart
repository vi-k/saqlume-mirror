@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/page_marks_script.dart';

/// The browser the script runs in, where the machine has one: the engines of
/// the window's own pages are seen only in a built app.
final _browser = [
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/usr/bin/google-chrome',
  '/usr/bin/chromium',
  '/usr/bin/chromium-browser',
].where((path) => File(path).existsSync()).firstOrNull;

/// What a case's steps use: a press and a move where the pointer would land,
/// what the script said of a kind, and a pause for its frames.
const _steps = '''
// A browser with no window draws two frames and no more.
globalThis.requestAnimationFrame = (step) => setTimeout(step, 16);
globalThis.cancelAnimationFrame = clearTimeout;
const heard = [];
console.info = (line) => {
  if (line.startsWith('saqlume-marks:')) heard.push(JSON.parse(line.slice(14)));
};
const said = (kind) => heard.filter((one) => one.kind === kind);
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const middle = (id) => {
  const r = document.getElementById(id).getBoundingClientRect();
  return [r.left + r.width / 2, r.top + r.height / 2];
};
const send = (type, x, y, more = {}) => {
  const event = new (type.startsWith('pointer') ? PointerEvent
    : type === 'wheel' ? WheelEvent : MouseEvent)(type, {
      clientX: x, clientY: y, bubbles: true, composed: true,
      cancelable: true, ...more});
  (document.elementFromPoint(x, y) ?? document.body).dispatchEvent(event);
  return event;
};
const press = (x, y) => {
  for (const type of ['pointermove', 'pointerdown', 'mousedown', 'pointerup',
    'mouseup', 'click']) send(type, x, y);
};
const held = (type, x, y) => send(type, x, y, {buttons: 1, pointerId: 1});
const drag = (x, y, toX, toY) => {
  send('pointermove', x, y);
  held('pointerdown', x, y);
  held('pointermove', (x + toX) / 2, (y + toY) / 2);
  held('pointermove', toX, toY);
  send('pointerup', toX, toY, {pointerId: 1});
  send('click', toX, toY);
};
const round = (numbers) => numbers.map((one) => Math.round(one * 1000) / 1000);
const key = (type, name, more = {}) => {
  const event = new KeyboardEvent(type, {
    key: name, bubbles: true, cancelable: true, ...more});
  document.body.dispatchEvent(event);
  return event;
};
''';

String _marks({
  bool on = true,
  List<({int number, String selector, String? trace, Rect? part})> marks =
      const [],
  ({String id, String? selector, String? trace, Rect? part})? chosen,
}) => pageMarksScript(
  (on: on, hover: true, marks: marks, chosen: chosen),
  token: 't',
  colour: '#E5484D',
);

/// What [steps], the body of a script's function, returns in a page of
/// [body].
Future<Object?> _run(String body, String steps) async {
  final folder = Directory.systemTemp.createTempSync('page-marks');
  addTearDown(() => folder.deleteSync(recursive: true));
  final page = File('${folder.path}/page.html')
    ..writeAsStringSync('''
<!doctype html><meta charset="utf-8">
<style>body { margin: 0; font: 16px sans-serif }
img { display: block; height: 100px }</style>
$body
<script>$_steps
(async () => {
  let out;
  try { out = await (async () => { $steps })(); }
  catch (error) { out = 'threw ' + error + error.stack; }
  const pre = document.createElement('pre');
  pre.id = 'out';
  pre.textContent = btoa(unescape(encodeURIComponent(JSON.stringify(out))));
  document.documentElement.append(pre);
})();
</script>''');
  final result = await Process.run(_browser!, [
    '--headless=new',
    '--disable-gpu',
    '--no-first-run',
    '--hide-scrollbars',
    '--window-size=800,600',
    '--user-data-dir=${folder.path}/profile',
    '--virtual-time-budget=20000',
    '--dump-dom',
    'file://${page.path}',
  ]);
  final out = RegExp('<pre id="out">([^<]*)</pre>')
      .firstMatch('${result.stdout}');
  if (out == null) fail('no answer of the page: ${result.stderr}');
  return jsonDecode(utf8.decode(base64.decode(out.group(1)!)));
}

void _case(String name, Future<void> Function() body) => test(
  name,
  body,
  skip: _browser == null ? 'no browser on this machine' : false,
  timeout: const Timeout(Duration(minutes: 2)),
);

void main() {
  _case(
    'a press chooses a button turned off, and the page hears nothing',
    () async {
      final out = await _run(
        '''
<button id="off" disabled>Save  it</button>
<a id="away" href="#gone">Away</a>
<script>let pressed = 0;
document.addEventListener('click', () => pressed++);</script>''',
        '''
${_marks()}
press(...middle('off'));
press(...middle('away'));
return {chosen: said('chosen'), pressed, hash: location.hash};''',
      ) as Map;
      final [off, away] = out['chosen'] as List;
      expect(off, containsPair('selector', '#off'));
      expect(off, containsPair('trace', null));
      expect(off, containsPair('element', 'button#off'));
      expect(off, containsPair('said', 'Save it'));
      expect(off, containsPair('token', 't'));
      expect(off['rect'], hasLength(4));
      expect(away, containsPair('selector', '#away'));
      expect(off['id'], isNot(away['id']));
      expect(out['pressed'], 0);
      expect(out['hash'], '');
    },
  );

  _case('off, the page takes its presses again', () async {
    final out = await _run('<button id="b">B</button>', '''
let pressed = 0;
document.getElementById('b').onclick = () => pressed++;
${_marks()}
press(...middle('b'));
${_marks(on: false)}
press(...middle('b'));
return {pressed, left: !!document.querySelector('saqlume-marks')};''');
    expect(out, {'pressed': 1, 'left': false});
  });

  _case('an element with no id of its own is found by its path, and not once '
      'a neighbour took its place', () async {
    final out = await _run(
      '''
<div id="list"><p>one</p><p>two</p><p>three</p></div>
<p id="a b">spaced</p><i id="twin">1</i><i id="twin">2</i>''',
      '''
${_marks()}
const second = document.querySelectorAll('#list p')[1];
const r = second.getBoundingClientRect();
press(r.left + 5, r.top + 5);
press(...middle('a b'));
const twin = document.querySelectorAll('i')[1].getBoundingClientRect();
press(twin.left + 2, twin.top + 5);
const [path, spaced, twins] = said('chosen');
const again = async (one) => {
  heard.length = 0;
  const state = {on: true, hover: true, marks: [],
    chosen: {id: 'new' + Math.random(), selector: one.selector, trace: one.trace}};
  saqlumeMarks.state(state);
  await sleep(1500);
  return said('place').map((one) => one.rect);
};
const there = await again(path);
document.querySelector('#list p').remove();
const moved = await again(path);
return {path, spaced, twins, there, moved};''',
    ) as Map;
    expect(out['path']['selector'], '#list > p:nth-of-type(2)');
    expect(out['path']['trace'], hasLength(16));
    expect(out['path']['element'], 'p');
    expect(out['spaced']['selector'], r'#a\ b');
    expect(out['spaced']['element'], 'p');
    expect(out['twins']['selector'], 'html > body > i:nth-of-type(2)');
    expect(out['there'], [out['path']['rect']]);
    // No more there: said once it has not come back.
    expect(out['moved'], [null]);
  });

  _case('inside a modal dialog and an open menu, which stays open', () async {
    final out = await _run(
      '''
<button id="behind">Behind</button>
<dialog id="d"><button id="in">In</button></dialog>
<div id="menu" popover style="margin: 0; left: 300px; top: 300px"><b id="item">Item</b></div>''',
      '''
${_marks()}
await sleep(300);
document.getElementById('d').showModal();
send('pointermove', ...middle('in'));
press(...middle('in'));
document.getElementById('d').close();
await sleep(600);
press(...middle('behind'));
const menu = document.getElementById('menu');
menu.showPopover();
await sleep(600);
send('pointermove', ...middle('item'));
press(...middle('item'));
return {chosen: said('chosen').map((one) => one.selector),
  open: menu.matches(':popover-open')};''',
    );
    expect(out, {
      'chosen': ['#in', '#behind', '#item'],
      'open': true,
    });
  });

  _case('a page inside the page is chosen whole', () async {
    final out = await _run(
      '<iframe id="f" srcdoc="<button>x</button>"></iframe>',
      '''
${_marks()}
press(...middle('f'));
return said('chosen').map((one) => one.selector);''',
    );
    expect(out, ['#f']);
  });

  _case('the wheel scrolls what is under the pointer, and the place goes '
      'with it', () async {
    final out = await _run(
      '''
<div id="box" style="height: 100px; overflow: auto">
<p id="row" style="margin: 0; height: 40px">row</p>
<div style="height: 1000px"></div></div>''',
      '''
${_marks()}
press(...middle('row'));
const from = said('chosen')[0].rect[1];
const wheel = send('wheel', 50, 50, {deltaY: 30});
await sleep(100);
const places = said('place').map((one) => one.rect);
send('wheel', 50, 50, {deltaY: 200});
await sleep(500);
return {from, top: document.getElementById('box').scrollTop,
  taken: wheel.defaultPrevented, places, after: said('place').at(-1).rect};''',
    ) as Map;
    expect(out['taken'], isTrue);
    expect(out['top'], 230);
    // What is seen of it; scrolled away, where it would be.
    expect(out['places'], [
      [0, 0, 800, 10],
    ]);
    expect(out['after'], [0, out['from'] - 230, 800, 40]);
  });

  _case('Escape is the window\'s while on, one a press', () async {
    final out = await _run('<input id="i">', '''
let page = 0;
document.addEventListener('keydown', () => page++);
${_marks()}
key('keydown', 'a');
const esc = key('keydown', 'Escape');
${_marks(on: false)}
key('keydown', 'Escape', {repeat: true});
key('keyup', 'Escape');
const own = key('keydown', 'Escape');
return {page, esc: said('esc').length, taken: esc.defaultPrevented,
  own: own.defaultPrevented};''');
    expect(out, {'page': 2, 'esc': 1, 'taken': true, 'own': false});
  });

  _case('a shot: the element scrolled into view, then where it is', () async {
    final out = await _run(
      '<div style="height: 2000px"></div><p id="low" '
          'style="margin: 0; height: 40px">low</p>',
      '''
${_marks(chosen: (id: 'x', selector: '#low', trace: null, part: null))}
${pageStampScript('s', [for (var i = 0; i < pageStampSquares; i++) i.isEven])}
const stamped = said('stamped').length;
${pageHideScript('s')}
const wheel = send('wheel', 50, 50, {deltaY: 30});
${pageShowScript('s')}
return {stamped, hidden: said('hidden'), still: wheel.defaultPrevented};''',
    ) as Map;
    expect(out['stamped'], 1);
    expect(out['still'], isTrue);
    final [hidden] = out['hidden'] as List;
    final [_, height] = hidden['view'] as List;
    expect(hidden['id'], 's');
    expect(hidden['rect'], [0, height - 40, 800, 40]);
  });

  _case('the same script again keeps the place being written of', () async {
    final out = await _run('<p>a</p><b id="b">b</b>', '''
${_marks()}
press(...middle('b'));
const {id, selector, trace} = said('chosen')[0];
document.getElementById('b').id = 'other';
heard.length = 0;
${_marks()}
saqlumeMarks.state({on: true, hover: true, marks: [],
  chosen: {id, selector, trace}});
await sleep(700);
return {places: said('place').map((one) => one.rect !== null),
  hosts: document.querySelectorAll('saqlume-marks').length};''');
    // Its element is the one it was, whatever its id is now.
    expect(out, {
      'places': [true],
      'hosts': 1,
    });
  });

  _case('a frame drawn is a part of the picture under it, as large as the '
      'picture is shown, and gone with another picture', () async {
    final out = await _run(
      '<img id="pic" alt="Phone" src="$_picture">',
      '''
${_marks()}
await document.getElementById('pic').decode();
drag(20, 20, 120, 70);
const all = said('chosen');
const [one] = all;
const picture = document.getElementById('pic');
picture.style.width = '400px';
await sleep(300);
const larger = said('place').at(-1).rect;
const again = async () => {
  heard.length = 0;
  saqlumeMarks.state({on: true, hover: true, marks: [], chosen: {
    id: 'new' + Math.random(), selector: one.selector, trace: one.trace,
    part: one.part}});
  await sleep(1500);
  return said('place').map((one) => one.rect);
};
saqlumeMarks.state({on: true, hover: true, marks: [], chosen: null});
const there = await again();
saqlumeMarks.state({on: true, hover: true, marks: [], chosen: null});
picture.src = picture.src + '%20';
const other = await again();
return {count: all.length, one, part: round(one.part), larger, there, other};''',
    ) as Map;
    // One, the click that ends the press choosing nothing more.
    expect(out['count'], 1);
    final one = out['one'] as Map;
    expect(one['selector'], '#pic');
    expect(one['trace'], hasLength(16));
    expect(one['said'], 'Phone');
    // Inside the line drawn, which stands 3 points off.
    expect(one['rect'], [23, 23, 94, 44]);
    expect(out['part'], [0.115, 0.23, 0.585, 0.67]);
    expect(out['larger'], [46, 23, 188, 44]);
    expect(out['there'], [
      [46, 23, 188, 44],
    ]);
    expect(out['other'], [null]);
  });

  _case(
    'a picture the page keeps the pointer off is framed all the same',
    () async {
      final out = await _run(
        '<div id="box"><img id="pic" style="pointer-events: none" '
            'src="$_picture"></div>',
        '''
${_marks()}
await document.getElementById('pic').decode();
drag(20, 20, 120, 70);
return said('chosen').map((one) => one.selector);''',
      );
      expect(out, ['#pic']);
    },
  );

  _case('a frame around two of three blocks is a part of what holds them, '
      'and goes with it', () async {
    final out = await _run(
      '''
<style>p { margin: 0; height: 40px }</style>
<div id="list"><p>one</p><p>two</p><p>three</p></div>
<div style="height: 3000px"></div>''',
      '''
${_marks()}
drag(10, 2, 300, 78);
const [one] = said('chosen');
scrollTo(0, 20);
await sleep(300);
const scrolled = said('place').at(-1).rect;
// A block come under the others moves nothing.
document.getElementById('list').append(document.createElement('p'));
await sleep(300);
return {one, scrolled, last: said('place').at(-1).rect};''',
    ) as Map;
    final one = out['one'] as Map;
    expect(one['selector'], '#list');
    expect(one['said'], 'one two');
    expect(one['rect'], [13, 5, 284, 70]);
    expect(one['part'], [13, 5, 297, 75]);
    expect(out['scrolled'], [13, -15, 284, 70]);
    expect(out['last'], [13, -15, 284, 70]);
  });

  _case('of a text of many lines a frame says the words inside it', () async {
    final out = await _run(
      '<p id="p" style="margin: 0; width: 200px; line-height: 20px">'
          '${[for (var i = 0; i < 60; i++) 'word$i'].join(' ')}</p>',
      '''
${_marks()}
const text = document.getElementById('p').firstChild;
const range = document.createRange();
const at = text.data.indexOf('word59');
range.setStart(text, at);
range.setEnd(text, at + 6);
const r = range.getBoundingClientRect();
drag(r.left - 4, r.top - 4, r.right + 4, r.bottom + 4);
return said('chosen').map((one) => one.said);''',
    );
    expect(out, ['word59']);
  });

  _case('a picture changed by the page under a frame takes the frame off, '
      'and numbers of one corner stand side by side', () async {
    final out = await _run('<img id="pic" src="$_picture">', '''
const attach = Element.prototype.attachShadow;
let tree;
Element.prototype.attachShadow = function(how) { return tree = attach.call(this, how); };
${_marks()}
const pic = document.getElementById('pic');
await pic.decode();
drag(20, 20, 120, 70);
const {trace} = said('chosen')[0];
const mark = (number, part) => ({number, selector: '#pic', trace, part});
saqlumeMarks.state({on: false, hover: true, chosen: null,
  marks: [mark(1, [0.1, 0.3, 0.9, 0.9]), mark(2, [0.1, 0.3, 0.5, 0.5])]});
const shown = () => [...tree.querySelectorAll('div')]
  .filter((one) => /^[12]\$/.test(one.textContent) && one.style.display !== 'none')
  .map((one) => [one.style.left, one.style.top].map(parseFloat));
const both = shown();
pic.src += '%20';
await sleep(1500);
return {both, after: shown()};''') as Map;
    final [[left, top], [right, level]] = out['both'] as List;
    expect(level, top);
    expect(right - left, greaterThanOrEqualTo(18));
    expect(out['after'], isEmpty);
  });

  _case('an empty place of the page is framed too', () async {
    final out = await _run(
      '<p id="p" style="margin: 0">words</p>',
      '''
${_marks()}
drag(100, 300, 200, 400);
return said('chosen').map(({selector, said, rect}) => ({selector, said, rect}));''',
    );
    expect(out, [
      {
        'selector': 'html',
        'said': '',
        'rect': [103, 303, 94, 94],
      },
    ]);
  });

  _case('a press that hardly moved chooses the element; Escape, a press lost '
      'and the wheel leave the frame undrawn', () async {
    final out = await _run(
      '<button id="b" style="width: 200px; height: 100px">B</button>'
          '<div style="height: 3000px"></div>',
      '''
${_marks()}
drag(50, 50, 54, 53);
const short = said('chosen').map(({selector, part}) => ({selector, part}));
heard.length = 0;
held('pointerdown', 50, 50);
held('pointermove', 150, 90);
const wheel = send('wheel', 150, 90, {deltaY: 30, buttons: 1});
await sleep(100);
key('keydown', 'Escape');
key('keyup', 'Escape');
held('pointermove', 160, 90);
send('pointerup', 160, 90, {pointerId: 1});
send('click', 160, 90);
const escaped = [...heard];
// Let go where the page does not hear it.
held('pointerdown', 50, 50);
held('pointermove', 150, 90);
send('pointermove', 20, 20, {pointerId: 1});
send('pointerup', 20, 20, {pointerId: 1});
const lost = said('chosen').length;
key('keydown', 'Escape');
return {short, top: scrollY, taken: wheel.defaultPrevented, escaped, lost,
  esc: said('esc').length};''',
    );
    expect(out, {
      'short': [
        {'selector': '#b'},
      ],
      'top': 0,
      'taken': true,
      'escaped': <Object>[],
      'lost': 0,
      'esc': 1,
    });
  });

  _case('a press let go past the edge frames up to it', () async {
    final out = await _run('<div style="height: 3000px"></div>', '''
${_marks()}
const wide = innerWidth;
held('pointerdown', 700, 100);
const at = document.querySelector('saqlume-marks');
const past = (type, buttons) => at.dispatchEvent(new PointerEvent(type, {
  clientX: wide + 50, clientY: 200, buttons, pointerId: 1,
  bubbles: true, composed: true, cancelable: true}));
past('pointermove', 1);
past('pointerup', 0);
return {wide, rect: said('chosen')[0].rect};''') as Map;
    expect(out['rect'], [703, 103, (out['wide'] as num) - 706, 94]);
  });

  _case('two frames of one element are two places, and a shot scrolls to '
      'the frame, not to its element', () async {
    final out = await _run(
      '''
<div id="box" style="height: 200px; overflow: auto">
<div id="tall" style="height: 5000px">tall</div></div>
<div style="height: 2000px"></div>''',
      '''
const at = (id, top) => saqlumeMarks.state({on: true, hover: true, marks: [],
  chosen: {id, selector: '#tall', trace: null, part: [10, top, 110, top + 50]}});
${_marks()}
at('a', 10);
await sleep(200);
at('b', 100);
await sleep(200);
const places = said('place').map(({id, rect}) => [id, rect]);
at('c', 3000);
scrollTo(0, 500);
await sleep(200);
${pageStampScript('s', [for (var i = 0; i < pageStampSquares; i++) i.isEven])}
${pageHideScript('s')}
${pageShowScript('s')}
return {places, hidden: said('hidden')[0].rect};''',
    ) as Map;
    expect(out['places'], [
      [
        'a',
        [10, 10, 100, 50],
      ],
      [
        'b',
        [10, 100, 100, 50],
      ],
    ]);
    // Whole, at the foot of its box, the box scrolled back in from above the
    // page, to its top: a shot has what is around it.
    expect(out['hidden'], [10, 150, 100, 50]);
  });
}

/// A picture of 200 by 100.
const _picture =
    "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' "
    "width='200' height='100'%3E%3Crect width='200' height='100' "
    "fill='teal'/%3E%3C/svg%3E";

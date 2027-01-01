import { create, focusAt } from './strip-model.js';

const stacked = () => [
  { windows: ['editor-1', 'notes-2'], width: 1 / 2 },
  { windows: ['terminal-3'], width: 1 / 3 },
  { windows: ['browser-4'], width: 1 / 2 },
  { windows: ['plain-5'], width: 1 / 3 },
];

const loose = () => [
  { windows: ['editor-1'], width: 1 / 2 },
  { windows: ['notes-2'], width: 1 / 3 },
  { windows: ['terminal-3'], width: 1 / 2 },
  { windows: ['browser-4'], width: 1 / 3 },
];

const focused = (s) => s.columns[s.col]?.windows[s.win];
const columnOf = (s, id) => s.columns.find((c) => c.windows.includes(id));
const indexOf = (s, id) => s.columns.findIndex((c) => c.windows.includes(id));

export const start = (lesson) => focusAt(create(lesson.columns()), lesson.col ?? 0, lesson.win ?? 0);

export const lessons = [
  {
    title: 'Move the focus',
    text: 'Hold Control + Option and press Right Arrow until you reach Messages. The strip scrolls just far enough to keep the window in view.',
    keys: ['focusCol:-1', 'focusCol:1'],
    columns: stacked,
    done: (s) => focused(s) === 'plain-5',
  },
  {
    title: 'Up and down a column',
    text: 'Zed and Notes share a column. Press Control + Option + Down Arrow to focus Notes.',
    keys: ['focusWin:-1', 'focusWin:1'],
    columns: stacked,
    done: (s) => focused(s) === 'notes-2',
  },
  {
    title: 'Add Shift to move the window',
    text: 'Press Control + Option + Shift + Right Arrow to pull Notes out of the stack and into its own column.',
    keys: ['moveWindow:-1', 'moveWindow:1'],
    columns: stacked,
    win: 1,
    done: (s) => indexOf(s, 'notes-2') > 0 && columnOf(s, 'notes-2')?.windows.length === 1,
  },
  {
    title: 'Join a column',
    text: 'Press Control + Option + Shift + Left Arrow to stack Notes under Zed.',
    keys: ['moveWindow:-1', 'moveWindow:1'],
    columns: loose,
    col: 1,
    done: (s) => columnOf(s, 'notes-2') === columnOf(s, 'editor-1'),
  },
  {
    title: 'Reorder a stack',
    text: 'Move Zed below Notes with Control + Option + Shift + Down Arrow.',
    keys: ['swapWindow:-1', 'swapWindow:1'],
    columns: stacked,
    done: (s) => columnOf(s, 'editor-1')?.windows.join() === 'notes-2,editor-1',
  },
  {
    title: 'Move a whole column',
    text: 'Press Control + Option + Command + Right Arrow to swap places. Zed and Notes stay together.',
    keys: ['moveColumn:-1', 'moveColumn:1'],
    columns: stacked,
    done: (s) => indexOf(s, 'editor-1') > 0 && columnOf(s, 'editor-1')?.windows.join() === 'editor-1,notes-2',
  },
  {
    title: 'Cycle the width',
    text: 'Control + Option + S cycles through three widths. Add Shift to go back. Make Ghostty fill two thirds of the screen.',
    keys: ['cycleWidth:-1', 'cycleWidth:1'],
    columns: stacked,
    col: 1,
    done: (s) => {
      const c = columnOf(s, 'terminal-3');
      return !!c && !c.full && Math.abs(c.width - 2 / 3) < 1e-6;
    },
  },
  {
    title: 'Full width',
    text: 'Press Control + Option + Shift + Return to stretch Safari across the screen. Press it again to go back.',
    keys: ['toggleFull:'],
    columns: stacked,
    col: 2,
    done: (s) => !!columnOf(s, 'browser-4')?.full,
  },
  {
    title: 'Tabs',
    text: 'Press Control + Option + W to turn the stack into tabs. Press Control + Option + Down Arrow to bring Notes to the front.',
    keys: ['toggleTabbed:', 'focusWin:-1', 'focusWin:1'],
    columns: stacked,
    done: (s) => !!columnOf(s, 'notes-2')?.tabbed && focused(s) === 'notes-2',
  },
  {
    title: 'Free play',
    text: 'Try the buttons below or swipe sideways with two fingers. In OmniWM, the default is three fingers. Set your own keys in Settings under Shortcuts.',
    keys: null,
    columns: stacked,
    done: null,
  },
];

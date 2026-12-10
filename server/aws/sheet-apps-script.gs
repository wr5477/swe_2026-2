// Vinylo reports and feedback → this Google Sheet: one tab per kind with Korean headers, a 상태
// (status) dropdown and a 메모 column for handling each row, and a "요약" tab (QA #108).
//
//   요약                 fake door numbers per feature, and how many rows are still 새로 옴
//   피드백 (마이페이지)   feedback sent from My page
//   피드백 (가짜 문)      every tap on something not on sale yet, with its feedback if any
//   가사 신고             lyrics import reports
//   AI 번역 신고          AI translation reports
//
// Setup: paste into the Sheet's Extensions → Apps Script and keep your SECRET line. To start
// clean (deletes every row and tab!), run resetSheet once (pick it ▸ 실행). Then
// Deploy → Manage deployments → ✏️ the existing deployment → Version: New version → Deploy
// (a new deployment would change the URL the server posts to).
// First time ever: Deploy → New deployment → Web app (Execute as: Me, Who has access: Anyone); the
// web app URL and the secret go to the server as "url|secret" (deploy.env SHEET_WEBHOOK_FILE).
// The server (server/aws) posts each report here as JSON with the same secret; others are ignored.

const SECRET = 'PUT-A-LONG-RANDOM-SECRET-HERE';

const TZ = 'Asia/Seoul';
const yes = (v) => (v === true ? 'O' : '');
const time = (b) => Utilities.formatDate(new Date(b.createdAt), TZ, 'yyyy-MM-dd HH:mm:ss');
const who = (b) => (String(b.userId || '').startsWith('anon#') ? '비로그인' : '로그인');
const lines = (b) => {
  if (!b.lines) return '';
  try {
    return JSON.parse(b.lines).map((l) => `${l.index + 1}: ${l.original}${l.translation ? ` → ${l.translation}` : ''}`).join('\n');
  } catch (_) {
    return String(b.lines);
  }
};

const ITEMS = { premium: 'Premium', coins_3: 'LP 3개 충전', ad: '광고 보고 LP 받기' };
const SOURCES = { coin_chip: '홈 LP 칩', out_of_lp: 'LP 부족' };

// Handling: every tab ends with these two; new rows start as 새로 옴.
const STATUS = ['새로 옴', '확인함', '반영함', '무시'];
const STATUS_COLOR = { '새로 옴': '#FFF1B8', '확인함': '#DCE9FF', '반영함': '#D5F0DC', '무시': '#E8E8E8' };
const HANDLING = ['상태', '메모'];

// Each kind: its tab, and [header, value] per column (상태 and 메모 are added after these).
const TABS = {
  feedback: ['피드백 (마이페이지)', [
    ['시각 (한국)', time], ['종류', (b) => ({ bug: '버그', idea: '제안', other: '기타' })[b.category] || b.category],
    ['내용', (b) => b.message || ''], ['답장 메일', (b) => b.email || ''],
    ['로그인', who], ['기기', (b) => b.platform || ''], ['앱 버전', (b) => b.appVersion || ''], ['ID', (b) => b.id],
  ]],
  interest: ['피드백 (가짜 문)', [
    ['시각 (한국)', time], ['기능', (b) => ITEMS[b.item] || b.item], ['어디서', (b) => SOURCES[b.source] || b.source || ''],
    ['의견', (b) => b.comment || ''], ['알림 요청', (b) => yes(b.notify)], ['푸시 가능', (b) => yes(b.push)],
    ['로그인', who], ['기기', (b) => b.platform || ''], ['앱 버전', (b) => b.appVersion || ''],
    ['탭 ID', (b) => b.tapId || b.id], ['사용자', (b) => b.userId || ''],
  ]],
  lyrics: ['가사 신고', [
    ['시각 (한국)', time], ['이유', (b) => ({ wrong_song: '다른 곡 가사', sync: '싱크 안 맞음', missing: '빠진 줄', other: '기타' })[b.reason] || b.reason],
    ['곡', (b) => b.title], ['아티스트', (b) => b.artist],
    ['LRCLIB', (b) => (b.lrclibId == null ? b.source || '직접 입력' : `https://lrclib.net/tracks/${b.lrclibId}`)],
    ['길이(초)', (b) => (b.duration == null ? '' : Math.round(b.duration))], ['의견', (b) => b.comment || ''],
    ['로그인', who], ['기기', (b) => b.platform || ''], ['앱 버전', (b) => b.appVersion || ''], ['ID', (b) => b.id],
  ]],
  translation: ['AI 번역 신고', [
    ['시각 (한국)', time], ['이유', (b) => ({ wrong: '뜻이 틀림', awkward: '어색함', offensive: '부적절함', reading: '발음 표기', other: '기타' })[b.reason] || b.reason],
    ['곡', (b) => b.title], ['아티스트', (b) => b.artist],
    ['줄', (b) => lines(b) || (b.lineIndex == null ? '노래 전체' : `${Number(b.lineIndex) + 1}번째 줄`)], ['의견', (b) => b.comment || ''],
    ['엔진', (b) => [b.engine, b.model].filter(Boolean).join(' · ')], ['번역 언어', (b) => b.targetLanguage || ''],
    ['로그인', who], ['기기', (b) => b.platform || ''], ['앱 버전', (b) => b.appVersion || ''], ['ID', (b) => b.id],
  ]],
};
const ORDER = ['요약', '피드백 (마이페이지)', '피드백 (가짜 문)', '가사 신고', 'AI 번역 신고'];

function doPost(e) {
  const body = JSON.parse(e.postData.contents || '{}');
  if (body.secret !== SECRET) return ContentService.createTextOutput('forbidden');
  const kind = TABS[body.kind] ? body.kind : 'translation';
  const [, cols] = TABS[kind];
  const sheet = tab(kind);
  sheet.appendRow([
    ...cols.map(([, f]) => {
      const v = f(body);
      return v == null ? '' : v;
    }),
    '새로 옴', '',
  ]);
  if (!sheet.getParent().getSheetByName('요약')) summary();
  return ContentService.createTextOutput('ok');
}

const headersOf = (kind) => [...TABS[kind][1].map(([h]) => h), ...HANDLING];

/** The tab for [kind], made and styled the first time. */
function tab(kind) {
  const book = SpreadsheetApp.getActiveSpreadsheet();
  const name = TABS[kind][0];
  let sheet = book.getSheetByName(name);
  if (!sheet) {
    sheet = book.insertSheet(name);
    style(sheet, headersOf(kind));
  }
  return sheet;
}

// Column widths by header; long text columns wrap.
const WIDE = ['의견', '내용', '줄', '메모'];
const WIDTH = { '시각 (한국)': 150, '곡': 160, '아티스트': 130, 'LRCLIB': 200, '답장 메일': 170, '엔진': 170, '탭 ID': 110, 'ID': 110, '사용자': 110, '상태': 90 };

/** Gold frozen header; widths; wrapped long text; grey banding; the 상태 dropdown and its colors. */
function style(sheet, headers) {
  const n = headers.length;
  const rows = sheet.getMaxRows();
  sheet.getRange(1, 1, 1, n).setValues([headers]).setFontWeight('bold').setFontColor('#1A1405').setVerticalAlignment('middle');
  sheet.setRowHeight(1, 32);
  sheet.setFrozenRows(1);
  headers.forEach((h, i) => {
    const col = sheet.getRange(2, i + 1, rows - 1, 1);
    if (WIDE.includes(h)) {
      sheet.setColumnWidth(i + 1, 320);
      col.setWrap(true);
    } else {
      sheet.setColumnWidth(i + 1, WIDTH[h] || 100);
    }
    col.setVerticalAlignment('top');
  });
  for (const b of sheet.getBandings()) b.remove();
  sheet.getRange(1, 1, rows, n).applyRowBanding(SpreadsheetApp.BandingTheme.LIGHT_GREY, true, false).setHeaderRowColor('#F2C14E');

  const status = sheet.getRange(2, headers.indexOf('상태') + 1, rows - 1, 1);
  status.setDataValidation(SpreadsheetApp.newDataValidation().requireValueInList(STATUS, true).setAllowInvalid(false).build())
    .setHorizontalAlignment('center');
  sheet.setConditionalFormatRules(STATUS.map((s) =>
    SpreadsheetApp.newConditionalFormatRule().whenTextEqualTo(s).setBackground(STATUS_COLOR[s]).setRanges([status]).build()));
  // Hide what is rarely read: IDs.
  headers.forEach((h, i) => {
    if (['탭 ID', 'ID', '사용자'].includes(h)) sheet.hideColumns(i + 1);
  });
}

const col = (kind, header) => String.fromCharCode(65 + headersOf(kind).indexOf(header));

/**
 * "요약": fake door numbers per feature (taps = opened dialogs, by 탭 ID), and how many rows of
 * each tab are still 새로 옴. Formulas, so it stays right as rows come in.
 */
function summary() {
  const book = SpreadsheetApp.getActiveSpreadsheet();
  const old = book.getSheetByName('요약');
  if (old) book.deleteSheet(old);
  const s = book.insertSheet('요약', 0);
  const fd = `'${TABS.interest[0]}'!`;
  const c = (h) => col('interest', h);

  s.getRange('A1').setValue('가짜 문 (준비 중인 기능)').setFontWeight('bold').setFontSize(13);
  s.getRange('A2:F2').setValues([['기능', '탭 (창 연 횟수)', '사람 수', '알림 요청', '그중 푸시 가능', '의견']]);
  const items = Object.values(ITEMS);
  items.forEach((label, i) => {
    const r = 3 + i;
    const is = `${fd}${c('기능')}2:${c('기능')}="${label}"`;
    // COUNTUNIQUE counts FILTER's "no rows" error as one value, so check for rows first.
    const none = `COUNTIF(${fd}${c('기능')}2:${c('기능')}, "${label}")=0`;
    s.getRange(r, 1, 1, 6).setValues([[
      label,
      `=IF(${none}, 0, COUNTUNIQUE(FILTER(${fd}${c('탭 ID')}2:${c('탭 ID')}, ${is})))`,
      `=IF(${none}, 0, COUNTUNIQUE(FILTER(${fd}${c('사용자')}2:${c('사용자')}, ${is})))`,
      `=COUNTIFS(${fd}${c('기능')}2:${c('기능')}, A${r}, ${fd}${c('알림 요청')}2:${c('알림 요청')}, "O")`,
      `=COUNTIFS(${fd}${c('기능')}2:${c('기능')}, A${r}, ${fd}${c('푸시 가능')}2:${c('푸시 가능')}, "O")`,
      `=COUNTIFS(${fd}${c('기능')}2:${c('기능')}, A${r}, ${fd}${c('의견')}2:${c('의견')}, "<>")`,
    ]]);
  });
  const total = 3 + items.length;
  s.getRange(total, 1, 1, 6).setValues([[
    '합계', `=SUM(B3:B${total - 1})`, `=IFERROR(COUNTUNIQUE(${fd}${c('사용자')}2:${c('사용자')}), 0)`,
    `=SUM(D3:D${total - 1})`, `=SUM(E3:E${total - 1})`, `=SUM(F3:F${total - 1})`,
  ]]).setFontWeight('bold');

  const h = total + 2;
  s.getRange(h, 1).setValue('처리할 것 (상태가 "새로 옴")').setFontWeight('bold').setFontSize(13);
  s.getRange(h + 1, 1, 1, 2).setValues([['탭', '새로 옴']]);
  const todo = [
    ['피드백 (마이페이지)', 'feedback', null],
    ['피드백 (가짜 문) · 의견 있는 것', 'interest', '의견'],
    ['가사 신고', 'lyrics', null],
    ['AI 번역 신고', 'translation', null],
  ];
  todo.forEach(([label, kind, needs], i) => {
    const t = `'${TABS[kind][0]}'!`;
    const st = col(kind, '상태');
    const f = needs
      ? `=COUNTIFS(${t}${st}2:${st}, "새로 옴", ${t}${col(kind, needs)}2:${col(kind, needs)}, "<>")`
      : `=COUNTIF(${t}${st}2:${st}, "새로 옴")`;
    s.getRange(h + 2 + i, 1, 1, 2).setValues([[label, f]]);
  });

  for (const r of [2, h + 1]) s.getRange(r, 1, 1, r === 2 ? 6 : 2).setFontWeight('bold').setBackground('#F2C14E').setFontColor('#1A1405');
  s.getRange(h + 2, 2, todo.length, 1).setFontWeight('bold');
  s.setColumnWidth(1, 230);
  s.setColumnWidths(2, 5, 120);
  s.setFrozenRows(0);
  return s;
}

/**
 * Run once from the editor to start clean: DELETES every tab and row, then makes the five tabs,
 * empty and styled.
 */
function resetSheet() {
  const book = SpreadsheetApp.getActiveSpreadsheet();
  const keep = book.insertSheet('_tmp');
  for (const s of book.getSheets()) if (s.getSheetId() !== keep.getSheetId()) book.deleteSheet(s);
  for (const kind of Object.keys(TABS)) tab(kind);
  summary();
  book.deleteSheet(keep);
  ORDER.forEach((name, i) => {
    book.setActiveSheet(book.getSheetByName(name));
    book.moveActiveSheet(i + 1);
  });
  book.setActiveSheet(book.getSheetByName('요약'));
}

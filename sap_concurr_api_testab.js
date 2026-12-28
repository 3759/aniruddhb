// SAP Concur -> JSON files -> Amazon S3. Keep in the same folder as credentials.json.
// Node.js 18+ and AWS CLI. credentials.json: appID, clientSecret, companyUUID, companyRequestToken
//
// HOW IT WORKS (read this first)
//   1. Set up logging, folders and settings
//   2. Log in to Concur and get an access token
//   3. Get the list of reports changed in the last N days
//   4. For each report: find its owner, then fetch details, exceptions and expenses
//   5. For each expense: fetch allocations and attendees
//   6. Save each "table" to a local file (S3 upload is OFF for now)
//
// HOW TO RUN (the file name is whatever you saved it as)
//   node concur_to_s3_commented.js
//   To change a setting in PowerShell:  $env:DAYS=30; node concur_to_s3_commented.js
//   S3 upload is OFF. To turn it on:  $env:PUSH_S3='true'  (AWS CLI must be set up first)
//
// NODE.JS WORDS USED HERE
//   require(...)     load a library
//   const / let      a variable (const cannot be reassigned, let can)
//   async / await    "await" waits for slow work (like a web call) to finish
//   (x) => ...       a short way to write a function
//   `text ${x}`      text with a variable inside it
//   a || b           use a; if a is empty, use b
//   a?.b             read b only if a exists (avoids a crash)
//   ...x             "spread": copy all items or fields of x

const fs = require('fs');                              // read and write files
const path = require('path');                          // build folder and file paths
const { execFileSync } = require('child_process');     // run another program (here: aws)

// ---------- STEP 1: Logging ----------
// Daily log file in ..\logs (same as concurr_api_pull.js)
const logDir = path.join(__dirname, '..', 'logs');     // __dirname = folder of this script
fs.mkdirSync(logDir, { recursive: true });             // create the folder if it is missing
// en-CA gives the date as YYYY-MM-DD, which is safe in a file name
const logFile = path.join(logDir, `run_${new Date().toLocaleDateString('en-CA')}.log`);
// Change console.log and console.error so they print on screen AND write to the log file
for (const level of ['log', 'error']) {
  const original = console[level];                     // remember the normal function
  console[level] = (...args) => {
    original(...args);                                 // print on screen as usual
    const result = level === 'error' ? 'FAILED' : 'INFO';
    fs.appendFileSync(logFile, `${new Date().toLocaleString('en-IN')} ${result} ${args.join(' ')}\n`);
  };
}

// ---------- Settings ----------
const folder = 'C:\\Users\\Admin\\Documents\\concur-to-s3\\data\\APIdata';  // local output folder (change on another PC)
const S3 = process.env.S3_TARGET || 's3://testsapdump/sap_unload_space';    // process.env = environment variables
const DAYS = Number(process.env.DAYS || 7);                  // pull reports changed in the last 7 days
const CONTEXT = process.env.CONCUR_CONTEXT || 'TRAVELER';  // keep TRAVELER: the expense list supports only this
const PUSH_S3 = process.env.PUSH_S3 === 'true';          // false = only save local files, no S3 upload
const credentialsFile = path.join(__dirname, 'credentials.json');    // secrets (never share or commit)
const tokenFile = path.join(__dirname, 'concur_token.json');         // saved login token (also secret)

// The API links. {…} is filled in by the program.
const R = '/expensereports/v4/users/{userId}/context/{contextType}/reports/{reportId}';  // common start of report links
const API = {
  report_ids: '/api/v3.0/expense/reports?user=ALL&limit=100&modifiedDateAfter={since}',  // list of changed reports
  users: '/profile/identity/v4.1/Users/.search',          // find a user (POST request)
  report: R,                                               // report header
  expense: R + '/expenses',                                // expense lines of a report
  exceptions: '/expensereports/v4/reports/{reportId}/exceptions',  // warnings (company-token link)
  allocation: R + '/expenses/{expenseId}/allocations',     // cost split of one expense
  attendee: '/expensereports/v4/reports/{reportId}/expenses/{expenseId}/attendees',  // people on one expense
};

// ---------- STEP 2: Login ----------
let session;    // filled by login(): { base: server address, access: access token }
async function login() {
  // Read a JSON file. replace() removes a hidden character (BOM) that Windows editors may add
  const read = f => JSON.parse(fs.readFileSync(f, 'utf8').replace(/^\uFEFF/, ''));
  const c = read(credentialsFile);
  const saved = fs.existsSync(tokenFile) ? read(tokenFile) : null;   // was there an earlier login?
  const base = saved ? saved.base : (process.env.CONCUR_BASE || 'https://us.api.concursolutions.com');
  // First run: log in with the company token. Later runs: use the saved refresh token.
  const grant = saved
    ? { grant_type: 'refresh_token', refresh_token: saved.refresh_token }
    : { grant_type: 'password', credtype: 'authtoken', username: c.companyUUID, password: c.companyRequestToken };
  const res = await fetch(`${base}/oauth2/v0/token`, {     // fetch = make a web request
    method: 'POST',
    body: new URLSearchParams({ client_id: c.appID, client_secret: c.clientSecret, ...grant }),
  });
  if (!res.ok) throw new Error(`token status ${res.status} ${await res.text()}`);  // stop if login failed
  const t = await res.json();
  session = { base: t.geolocation || base, access: t.access_token };  // Concur may tell us which server to use
  // Save the refresh token for the next run
  fs.writeFileSync(tokenFile, JSON.stringify({ base: session.base, refresh_token: t.refresh_token || saved.refresh_token }));
}

// ---------- Web call helper ----------
// ONE generic call for every link
async function call(link, values = {}) {
  // Replace each {name} in the link with values.name (encoded so it is safe in a URL)
  const filled = link.replace(/\{(\w+)\}/g, (_, k) => encodeURIComponent(values[k]));
  const url = filled.startsWith('http') ? filled : session.base + filled;   // add server name if missing
  const res = await fetch(url, { headers: { Authorization: `Bearer ${session.access}`, Accept: 'application/json' } });
  if (!res.ok) throw new Error(`${res.status} ${url}`);    // any error status stops this call
  const text = await res.text();
  return text ? JSON.parse(text) : [];                     // empty reply = empty list
}

// Find one user by login ID. This API needs a POST request (it only searches), so it does not use call()
async function findUser(loginId) {
  const res = await fetch(session.base + API.users, {
    method: 'POST',
    headers: { Authorization: `Bearer ${session.access}`, 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify({
      schemas: ['urn:ietf:params:scim:api:messages:concur:2.0:SearchRequest'],
      filter: `userName eq "${loginId}"`,
    }),
  });
  if (!res.ok) throw new Error(`user search ${res.status}`);
  const found = await res.json();
  // Check that the returned user really is the one we asked for
  const user = found.Resources?.find(u => u.userName?.toLowerCase() === loginId.toLowerCase());
  if (!user) throw new Error('user not found: ' + loginId);
  return user;
}

// ---------- Collecting data in memory ----------
const tables = {};   // example: { report: [row, row], expense: [row, ...] }
// Turn any reply shape (array, {content}, {Items}, single object) into an array
const list = x => Array.isArray(x) ? x : (x?.content || x?.Items || (x ? [x] : []));
// Add rows to a table, attaching IDs (reportId, expenseId) so tables can be joined later
const keep = (name, data, ids = {}) =>
  (tables[name] ||= []).push(...list(data).map(r => ({ ...r, ...ids })));   // ||= creates the table if missing

// ---------- Main program ----------
async function main() {
  await login();

  // STEP 3: Get the changed reports
  // 86400000 = milliseconds in one day. slice(0, 10) keeps only YYYY-MM-DD
  const since = new Date(Date.now() - DAYS * 86400000).toISOString().slice(0, 10);
  const reports = [];
  let page = await call(API.report_ids, { since });
  while (true) {                          // results come in pages of up to 100
    reports.push(...(page.Items || []));
    if (!page.NextPage) break;            // no more pages: leave the loop
    page = await call(page.NextPage);     // get the next page
  }
  keep('report_ids', reports);
  console.log('reports found:', reports.length);

  // STEP 4: Details of each report
  const users = {};       // cache, so each user is looked up only once
  let failures = 0;       // how many reports failed
  for (const r of reports) {
    try {                 // if one report fails, continue with the others
      const login_ = r.OwnerLoginID;      // the _ avoids confusion with the login() function
      if (!users[login_]) {
        users[login_] = await findUser(login_);
        keep('users', users[login_]);
      }
      const v = { userId: users[login_].id, contextType: CONTEXT, reportId: r.ID };  // values for the links
      const ids = { reportId: r.ID };
      keep('report', await call(API.report, v), ids);
      keep('exceptions', await call(API.exceptions, v), ids);
      const expenses = list(await call(API.expense, v));
      keep('expense', expenses, ids);

      // STEP 5: Details of each expense
      for (const e of expenses) {
        const ev = { ...v, expenseId: e.expenseId };
        const eids = { ...ids, expenseId: e.expenseId };
        keep('allocation', await call(API.allocation, ev), eids);
        const a = await call(API.attendee, ev);             // reply is an object with the list inside
        keep('attendee', a.expenseAttendeeList || [], eids);
      }
    } catch (err) {
      failures++;
      console.error('report', r.ID, 'failed:', err.message);
    }
  }

  // STEP 6: Save each table to a file (and upload only if PUSH_S3 is true)
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');   // time (UTC) used in file names
  fs.mkdirSync(folder, { recursive: true });
  for (const [name, rows] of Object.entries(tables)) {
    if (!rows.length) continue;                                   // skip empty tables
    const file = path.join(folder, `${name}_${stamp}.json`);
    fs.writeFileSync(file, rows.map(x => JSON.stringify(x)).join('\n'));   // one JSON record per line
    console.log('saved', name, rows.length, 'rows to', file);
    if (!PUSH_S3) continue;                                       // S3 upload is OFF
    execFileSync('aws', ['s3', 'cp', file, `${S3}/${name}/`, '--region', 'us-east-1', '--only-show-errors']);  // upload
    console.log('uploaded', name, rows.length, 'rows');
  }
  process.exitCode = failures ? 1 : 0;   // 0 = success, 1 = something failed (useful for schedulers)
}

// Start the program, and log any error that was not handled above
main().catch(err => { console.error('run failed:', err.message); process.exitCode = 1; });
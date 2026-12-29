// TEST SCRIPT: pulls ONLY report_ids (APPROVED reports changed in the last 7 days).
// Keep credentials.json (appID, clientSecret, refreshToken) in the same folder. Node.js 18+.
// Run in PowerShell:  node concur_test_report_ids.js

const fs = require('fs');                              // read and write files
const path = require('path');                          // build folder and file paths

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
const folder = path.join(__dirname, 'data', 'APIdata');  // local output folder, next to this script
const DAYS = 7;                                              // fixed: last 7 days only
const credentialsFile = path.join(__dirname, 'credentials.json');    // secrets (never share or commit)
const tokenFile = path.join(__dirname, 'concur_token.json');         // saved login token (also secret)

// The only API link used in this test
const API = {
  report_ids: '/api/v3.0/expense/reports?user=ALL&limit=100&approvalStatusCode=A_APPR&modifiedDateAfter={since}',
};

// ---------- STEP 2: Login ----------
let session;    // filled by login(): { base: server address, access: access token }
async function login() {
  // Read a JSON file. replace() removes a hidden character (BOM) that Windows editors may add
  const read = f => JSON.parse(fs.readFileSync(f, 'utf8').replace(/^\uFEFF/, ''));
  const c = read(credentialsFile);
  const saved = fs.existsSync(tokenFile) ? read(tokenFile) : null;   // was there an earlier login?
  const base = saved ? saved.base : (process.env.CONCUR_BASE || 'https://us2.api.concursolutions.com');
  // Refresh token: the saved one if there is one, otherwise the one in credentials.json (first run)
  const refreshToken = saved?.refresh_token || c.refreshToken;
  // The company token is used only when there is no refresh token at all
  const grant = refreshToken
    ? { grant_type: 'refresh_token', refresh_token: refreshToken }
    : { grant_type: 'password', credtype: 'authtoken', username: c.companyUUID, password: c.companyRequestToken };
  const res = await fetch(`${base}/oauth2/v0/token`, {     // fetch = make a web request
    method: 'POST',
    body: new URLSearchParams({ client_id: c.appID, client_secret: c.clientSecret, ...grant }),
  });
  if (!res.ok) throw new Error(`token status ${res.status} ${await res.text()}`);  // stop if login failed
  const t = await res.json();
  session = { base: t.geolocation || base, access: t.access_token };  // Concur may tell us which server to use
  // Save the refresh token for the next run
  fs.writeFileSync(tokenFile, JSON.stringify({ base: session.base, refresh_token: t.refresh_token || refreshToken }));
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

// ---------- Main program ----------
async function main() {
  await login();
  console.log('login OK:', session.base);

  const since = new Date(Date.now() - DAYS * 86400000).toISOString().slice(0, 10);
  const reports = [];
  let page = await call(API.report_ids, { since });
  while (true) {                          // results come in pages of up to 100
    reports.push(...(page.Items || []));
    if (!page.NextPage) break;
    page = await call(page.NextPage);
  }
  console.log('approved reports changed since', since, ':', reports.length);
  if (!reports.length) return;

  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  fs.mkdirSync(folder, { recursive: true });
  const file = path.join(folder, `report_ids_${stamp}.json`);
  fs.writeFileSync(file, reports.map(x => JSON.stringify(x)).join('\n'));
  console.log('saved', file);
}

// err.cause shows the real reason behind "fetch failed"
main().catch(err => {
  console.error('run failed:', err.message, err.cause?.code || '', err.cause?.message || '');
  process.exitCode = 1;
});
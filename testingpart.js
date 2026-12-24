const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

// Folder where the JSON files are saved
const folder = 'C:\\Users\\Admin\\Documents\\concur-api-sample-code-main\\SampleCode\\APIdata';

// Email settings (change these)
const mailFrom = 'sender@yourcompany.com';
const mailTo = 'aniruddhbanerjee9@gmail.com';
const smtp = 'smtp.gmail.com'; // Microsoft 365: smtp.office365.com
const credFile = path.join(__dirname, 'mailcred.xml');

// Lines of this run, used as the email text
const lines = [];

// One log file per day in SampleCode\logs
const logDir = path.join(__dirname, '..', 'logs');
fs.mkdirSync(logDir, { recursive: true });
const logFile = path.join(logDir, `run_${new Date().toLocaleDateString('en-CA')}.log`);
for (const level of ['log', 'error']) {
  const original = console[level];
  console[level] = (...args) => {
    original(...args);
    const result = level === 'error' ? 'FAILED' : 'INFO';
    const line = `${new Date().toLocaleString('en-IN')} ${result} ${args.join(' ')}`;
    lines.push(line);
    fs.appendFileSync(logFile, line + '\n');
  };
}

// S3 target
const bucket = 'testsapdump';
const prefix = 'sap_unload_space';
const region = 'us-east-1';

// ================= HOW TO SWITCH TO SAP CONCUR =================
// 1. Remove the 2 lines that open and close each "SAP CONCUR ONLY" block (the /* and */ lines).
// 2. Delete every "TEST ONLY" block, from its >>> line to its <<< line.
// ================================================================

// >>> TEST ONLY (dummyjson): full web addresses. Delete this block when using Concur.
const apis = {
  products: 'https://dummyjson.com/products',
  users: 'https://dummyjson.com/users',
};
// <<< END TEST ONLY

/* >>> SAP CONCUR ONLY: add one line per API (path only, without the Concur web address)
const apis = {
  expense_reports: '/api/v3.0/expense/reports?user=ALL&limit=100',
  expense_entries: '/api/v3.0/expense/entries?user=ALL&limit=100',
};
<<< END SAP CONCUR ONLY */

/* >>> SAP CONCUR ONLY: Concur data center, and the files that keep the login details
const BASE = 'https://us.api.concursolutions.com';
const credentialsFile = path.join(__dirname, 'credentials.json');
const tokenFile = path.join(__dirname, 'concur_token.json');

// First run: create the empty credentials.json and stop
if (!fs.existsSync(credentialsFile)) {
  const empty = { appID: '', clientSecret: '', companyUUID: '', companyRequestToken: '' };
  fs.writeFileSync(credentialsFile, JSON.stringify(empty, null, 2));
  console.log('credentials.json created. Fill in the 4 values and run again:', credentialsFile);
  process.exit(0);
}
<<< END SAP CONCUR ONLY */

// Create the folder if it doesn't exist
fs.mkdirSync(folder, { recursive: true });

let failures = 0;

// Runs a PowerShell command; values are passed safely as environment variables
function powershell(command, values = {}) {
  execFileSync('powershell.exe', ['-NoProfile', '-Command', `$ErrorActionPreference = 'Stop'; ${command}`], {
    env: { ...process.env, ...values },
    stdio: 'pipe',
  });
}

// First time only: ask for the mail password and save it encrypted
if (!fs.existsSync(credFile)) {
  try {
    powershell('Get-Credential | Export-Clixml $env:CRED', { CRED: credFile });
  } catch (err) {
    // The data load still runs; only the email will fail
    console.error('mail password not saved:', err.message);
  }
}

/* >>> SAP CONCUR ONLY: log in, using the saved refresh token, or the request token the first time
async function login() {
  const c = JSON.parse(fs.readFileSync(credentialsFile, 'utf8').replace(/^\uFEFF/, ''));
  const saved = fs.existsSync(tokenFile) ? JSON.parse(fs.readFileSync(tokenFile, 'utf8')) : null;
  const grant = saved
    ? { grant_type: 'refresh_token', refresh_token: saved.refresh_token }
    : { grant_type: 'password', credtype: 'authtoken', username: c.companyUUID, password: c.companyRequestToken };
  const base = saved ? saved.base : BASE;
  const res = await fetch(`${base}/oauth2/v0/token`, {
    method: 'POST',
    body: new URLSearchParams({ client_id: c.appID, client_secret: c.clientSecret, ...grant }),
  });
  if (!res.ok) throw new Error(`token status ${res.status} ${await res.text()}`);
  const token = await res.json();
  const session = { base: token.geolocation || base, refresh_token: token.refresh_token || saved.refresh_token };
  fs.writeFileSync(tokenFile, JSON.stringify(session));
  return { base: session.base, access: token.access_token };
}
<<< END SAP CONCUR ONLY */

// >>> TEST ONLY (dummyjson): no login and no token needed. Delete this block when using Concur.
// Downloads one API. dummyjson keeps its list under the API name (products, users).
async function download(name, url, session) {
  const rows = [];
  while (url) {
    const res = await fetch(url);
    console.log(name, 'status =', res.status);
    if (!res.ok) throw new Error(`API returned ${res.status}`);
    const page = await res.json();
    const items = page[name];
    if (!Array.isArray(items)) throw new Error('no list of records found in the response');
    rows.push(...items);
    url = page.NextPage; // dummyjson has no next-page link, so the loop ends after one page
  }
  return rows;
}
// <<< END TEST ONLY

/* >>> SAP CONCUR ONLY: downloads every page of one API, using the access token
async function download(name, apiPath, session) {
  const rows = [];
  let url = session.base + apiPath;
  while (url) {
    const res = await fetch(url, { headers: { Authorization: `Bearer ${session.access}`, Accept: 'application/json' } });
    console.log(name, 'status =', res.status);
    if (!res.ok) throw new Error(`API returned ${res.status}`);
    const page = await res.json();
    const items = page.Items || page.items || page.content;
    if (!Array.isArray(items)) throw new Error('no list of records found in the response');
    rows.push(...items);
    url = page.NextPage;
  }
  return rows;
}
<<< END SAP CONCUR ONLY */

async function main() {
  try {
    // >>> TEST ONLY (dummyjson): no login. Delete this line when using Concur.
    const session = null;
    // <<< END TEST ONLY

    /* >>> SAP CONCUR ONLY: log in
    const session = await login();
    <<< END SAP CONCUR ONLY */

    // Repeat for each API
    for (const [name, apiPath] of Object.entries(apis)) {
      try {
        const file = path.join(folder, `${name}.json`);
        const rows = await download(name, apiPath, session);
        fs.writeFileSync(file, JSON.stringify({ Items: rows }));
        console.log(name, 'rows =', rows.length);
        const target = `s3://${bucket}/${prefix}/${name}.json`;
        execFileSync('aws', ['s3', 'cp', file, target, '--region', region, '--only-show-errors'], { stdio: 'pipe' });
        console.log('uploaded to', target);
      } catch (err) {
        failures++;
        console.error(name, 'failed:', err.message);
      }
    }
  } catch (err) {
    failures++;
    console.error('login failed:', err.message);
  }

  // Email the result with the log file attached
  try {
    powershell(
      '[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; ' +
        'Send-MailMessage -From $env:MAIL_FROM -To $env:MAIL_TO -Subject $env:SUBJECT -Body $env:BODY ' +
        '-Attachments $env:LOG -SmtpServer $env:SMTP -Port 587 -UseSsl -Credential (Import-Clixml $env:CRED)',
      {
        MAIL_FROM: mailFrom,
        MAIL_TO: mailTo,
        SUBJECT: `Concur to S3 load: ${failures ? 'FAILED' : 'SUCCESS'}`,
        BODY: (failures ? 'There was a problem, please check.' : 'Everything is fine.') + '\n\n' + lines.join('\n'),
        LOG: logFile,
        SMTP: smtp,
        CRED: credFile,
      }
    );
    console.log('email sent to', mailTo);
  } catch (err) {
    failures++;
    console.error('email failed:', err.message);
  }

  // A non-zero exit code lets a scheduler see that the run failed
  process.exitCode = failures ? 1 : 0;
}

main();
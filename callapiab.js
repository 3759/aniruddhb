/**
 * Concur: get tokens -> download 2 tables -> save JSON files (no AWS)
 * Needs Node.js 18 or newer.
 *
 * CHANGE 1 is in credentials.json (created on the first run):
 *   appID, clientSecret, companyUUID, companyRequestToken
 */
const https = require('https');
const querystring = require('querystring');
const fs = require('fs');
const path = require('path');

// CHANGE 2 (only if your Concur is not in the US)
const HOST = 'us.api.concursolutions.com';

// CHANGE 3 (only if you want another folder; keep the double backslashes)
const OUTPUT_FOLDER = 'C:\\Users\\aniruddh.banerjee\\Downloads\\concur-api-sample-code-main\\concur-api-sample-code-main\\SampleCode\\APIdata';

// CHANGE 4 (only if you want other tables)
const tables = {
  expense_reports: '/api/v3.0/expense/reports?user=ALL&limit=100',
  expense_entries: '/api/v3.0/expense/entries?user=ALL&limit=100',
};

// No changes needed below this line
const credentialsFile = path.resolve(__dirname, 'credentials.json');
const tokenFile = path.resolve(__dirname, 'refreshTokenObjectFile.json');

// Read credentials.json, or create an empty one
function readCredentials() {
  if (!fs.existsSync(credentialsFile)) {
    const template = {
      appID: '',
      clientSecret: '',
      grantType: 'password',
      companyUUID: '',
      companyRequestToken: '',
      credentialType: 'authtoken',
    };
    fs.writeFileSync(credentialsFile, JSON.stringify(template, null, 2));
    throw new Error('Created credentials.json. Fill it in and run again.');
  }
  const c = JSON.parse(fs.readFileSync(credentialsFile, 'utf8'));
  if (!c.appID) throw new Error('Please fill in credentials.json.');
  return c;
}

// Ask Concur for a token
function requestToken(form) {
  const postData = querystring.stringify(form);
  const options = {
    host: HOST,
    method: 'POST',
    path: '/oauth2/v0/token',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      'Content-Length': Buffer.byteLength(postData),
    },
  };
  return new Promise((resolve, reject) => {
    const req = https.request(options, res => {
      let result = '';
      res.on('data', chunk => (result += chunk));
      res.on('end', () => {
        console.log('Token status =', res.statusCode);
        if (res.statusCode !== 200) {
          return reject(new Error('Authentication error: ' + result));
        }
        resolve(JSON.parse(result));
      });
    });
    req.on('error', reject);
    req.end(postData);
  });
}

// Use the saved refresh token, or get a new one
async function getBearerToken(c) {
  let saved;
  if (fs.existsSync(tokenFile)) {
    saved = JSON.parse(fs.readFileSync(tokenFile, 'utf8'));
  }

  if (!saved || saved.refresh_expires_in * 1000 <= Date.now()) {
    saved = await requestToken({
      client_id: c.appID,
      client_secret: c.clientSecret,
      grant_type: c.grantType,
      username: c.companyUUID,
      password: c.companyRequestToken,
      credtype: c.credentialType,
    });
    fs.writeFileSync(tokenFile, JSON.stringify(saved));
  }

  const bearer = await requestToken({
    client_id: c.appID,
    client_secret: c.clientSecret,
    grant_type: 'refresh_token',
    refresh_token: saved.refresh_token,
  });
  return bearer.access_token;
}

// Download each table page by page and save it as JSON
async function saveTables(bearerToken) {
  fs.mkdirSync(OUTPUT_FOLDER, { recursive: true });

  for (const [name, apiPath] of Object.entries(tables)) {
    let url = 'https://' + HOST + apiPath;
    const rows = [];

    while (url) {
      const res = await fetch(url, {
        headers: { Authorization: `Bearer ${bearerToken}`, Accept: 'application/json' },
      });
      console.log(name, 'status =', res.status);
      if (res.status !== 200) break;
      const page = await res.json();
      rows.push(...(page.Items || []));
      url = page.NextPage;
    }
    if (url) continue; // a page failed: do not save half a table

    const file = path.join(OUTPUT_FOLDER, `${name}.json`);
    fs.writeFileSync(file, JSON.stringify(rows, null, 2));
    console.log(name, 'rows =', rows.length, 'saved to', file);
  }
}

// Starts the app
(async () => {
  const credentials = readCredentials();
  const bearerToken = await getBearerToken(credentials);
  await saveTables(bearerToken);
})().catch(err => console.error(err.message, err.cause || ''));
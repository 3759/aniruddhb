const fs = require('fs');
const { execFileSync } = require('child_process');

const url = 'https://dummyjson.com/products';
const bucket = 'testsapdump';
const s3Folder = 'sap_unload_space';

try {
  const command = `$r = Invoke-WebRequest -UseBasicParsing -Uri '${url}' -OutFile 'products.json' -PassThru; $r.StatusCode`;
  const status = execFileSync('powershell', ['-NoProfile', '-Command', command]).toString().trim();
  console.log('status =', status);

  const data = JSON.parse(fs.readFileSync('products.json', 'utf8'));
  console.log('rows =', data.products.length);

  // Copy the file to S3
  execFileSync('aws', ['s3', 'cp', 'products.json', `s3://${bucket}/${s3Folder}/products.json`, '--region', 'us-east-1'], {
    stdio: 'inherit',
  });
  console.log('uploaded to S3');
} catch (err) {
  console.error('Failed:', err.message);
}
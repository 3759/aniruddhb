const fs = require('fs');

const tables = {
  sample_users: '/users',
  sample_posts: '/posts',
};

(async () => {
  for (const [name, apiPath] of Object.entries(tables)) {
    const res = await fetch('https://jsonplaceholder.typicode.com' + apiPath);
    console.log(name, 'status =', res.status);
    if (res.status !== 200) continue;

    const rows = await res.json();
    fs.writeFileSync(`${name}.json`, JSON.stringify(rows, null, 2));
    console.log(name, 'rows =', rows.length);
  }
})().catch(err => console.error(err.message));
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';

const assets = new Map([
  ['/', ['index.html', 'text/html']],
  ['/style.css', ['style.css', 'text/css']],
  ['/app.js', ['app.js', 'text/javascript']],
  ['/config.js', ['config.js', 'text/javascript']],
  ['/diagram.js', ['diagram.js', 'text/javascript']],
]);

createServer(async (request, response) => {
  const asset = assets.get(request.url?.split('?')[0]);
  if (!asset) {
    response.writeHead(404).end();
    return;
  }
  const [file, type] = asset;
  try {
    const content = await readFile(new URL('./docs/' + file, import.meta.url));
    response.writeHead(200, { 'Content-Type': type + '; charset=utf-8' }).end(content);
  } catch {
    response.writeHead(500).end();
  }
}).listen(8080, '127.0.0.1', () => {
  console.log('X3D VPN · http://127.0.0.1:8080/');
});

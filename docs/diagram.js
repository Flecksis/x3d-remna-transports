import { BASE_PORT, parsePort, transports } from './config.js';

const lines = [
  ['tcp', 'VLESS', 'TCP'],
  ['hy2', 'HY2', transports.hy2.family],
  ['grpc', 'gRPC', transports.grpc.family],
  ['xhttp', 'XHTTP', transports.xhttp.family],
];

export function startDiagram(canvas, initialSelection, initialPorts) {
  const ctx = canvas.getContext('2d');
  if (!ctx) return () => {};
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  let selection = initialSelection;
  let ports = initialPorts;
  let width = 0;
  let height = 0;
  let frame = 0;

  function path(points, color, weight = 1) {
    ctx.beginPath();
    ctx.moveTo(...points[0]);
    for (const point of points.slice(1)) ctx.lineTo(...point);
    ctx.strokeStyle = color;
    ctx.lineWidth = weight;
    ctx.stroke();
  }

  function draw(time) {
    ctx.clearRect(0, 0, width, height);
    const t = reducedMotion.matches ? 0 : time / 1000;
    const cx = width * 0.44;
    const cy = height * 0.51;
    const scale = Math.min(width * 0.24, height * 0.42);
    const angle = 0.58 + Math.sin(t * 0.55) * 0.30;
    const project = ([x, y, z]) => {
      const horizontal = x * Math.cos(angle) - z * Math.sin(angle);
      const depth = x * Math.sin(angle) + z * Math.cos(angle);
      return [cx + horizontal * scale, cy + (y * 0.91 + depth * 0.34) * scale];
    };

    for (let i = 0; i < 11; i++) {
      const side = 0.86 - i * 0.035;
      const z = (i - 5) * 0.118;
      const square = [[-side, -side, z], [side, -side, z], [side, side, z], [-side, side, z], [-side, -side, z]];
      path(square.map(project), `rgba(230,230,230,${0.15 + i * 0.046})`, i === 10 ? 1.65 : 1);
    }
    const a = 0.86;
    const b = 0.51;
    for (const [x, y] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) {
      path([project([a * x, a * y, -0.59]), project([b * x, b * y, 0.59])], '#aaa', 0.9);
    }

    ctx.font = '10px Consolas, monospace';
    lines.forEach(([id, name, family], index) => {
      const active = id === 'tcp' || selection.includes(id);
      const port = id === 'tcp' ? BASE_PORT : parsePort(ports[id]) ?? '-';
      const y = height * (0.22 + index * 0.18);
      const origin = project([0.51, (index - 1.5) * 0.26, 0.59]);
      const end = width * 0.79;
      const elbow = [width * (0.63 + index * 0.023), y];
      path([origin, [elbow[0] - 16, origin[1]], elbow, [end, y]], active ? '#838383' : '#494949');
      ctx.fillStyle = active ? '#ddd' : '#666';
      ctx.fillRect(end - 2, y - 2, 5, 5);
      ctx.fillText(name, end + 12, y - 3);
      ctx.fillStyle = active ? '#a4a4a4' : '#656565';
      ctx.fillText(`${port}/${family}`, end + 12, y + 11);
      if (active) {
        const progress = reducedMotion.matches ? 0.6 : (t * 0.75 + index * 0.24) % 1;
        const x = elbow[0] + (end - elbow[0]) * progress;
        ctx.fillStyle = '#f5f5f5';
        ctx.shadowBlur = 11;
        ctx.shadowColor = '#fff';
        ctx.fillRect(x, y - 1.5, 4, 3);
        ctx.shadowBlur = 0;
      }
    });
    if (!reducedMotion.matches) frame = requestAnimationFrame(draw);
  }

  function redraw() {
    cancelAnimationFrame(frame);
    draw(performance.now());
  }

  new ResizeObserver(() => {
    width = canvas.clientWidth;
    height = canvas.clientHeight;
    const ratio = Math.min(devicePixelRatio || 1, 2);
    canvas.width = width * ratio;
    canvas.height = height * ratio;
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
    redraw();
  }).observe(canvas);
  reducedMotion.addEventListener('change', redraw);
  return (nextSelection, nextPorts) => {
    selection = nextSelection;
    ports = nextPorts;
    if (reducedMotion.matches) redraw();
  };
}

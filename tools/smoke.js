#!/usr/bin/env node
// 端到端冒烟测试（零依赖，需 Git Bash）：隔离沙盒 + 管理器通道 + 外部访问通道。
// 用法：node tools/smoke.js
//
// 所有用例共享一个沙盒，顺序固定，新增用例不要依赖前序状态：
//   页面/状态 → 设置 → 服务启停 → 服务配置 → 命令 → 外部通道 → 登录锁定 → 外部访问参数 → disable
// 其中「服务启停」必须在「服务配置」之前（后者会替换示例服务）。
// 测试结束（含失败）会停桥、停沙盒服务、删临时沙盒根。
'use strict';

const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn, spawnSync } = require('child_process');

const REPO = path.resolve(__dirname, '..');
const MOCK = path.join(REPO, 'tools', 'mock-server.js');
const NODE = process.execPath;

let pass = 0;
let fail = 0;
// 外部通道强制改密后的新密码（沙盒首次登录用 admin，随后立即改掉）
const EXT_PW = 'SmokePass123';

function ok(name, cond, detail) {
    if (cond) {
        pass++;
        console.log('PASS ' + name);
    } else {
        fail++;
        console.log('FAIL ' + name + (detail ? ': ' + detail : ''));
    }
}

function eq(name, expected, actual) {
    ok(name, expected === actual, 'expected ' + JSON.stringify(expected) + ' got ' + JSON.stringify(actual));
}

function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
}

function freePort() {
    return new Promise((resolve, reject) => {
        const srv = http.createServer();
        srv.on('error', reject);
        srv.listen(0, '127.0.0.1', () => {
            const p = srv.address().port;
            srv.close(() => resolve(p));
        });
    });
}

function request(url, opts) {
    opts = opts || {};
    return new Promise((resolve, reject) => {
        const u = new URL(url);
        // 显式长度：Node 对 write(body) 默认 chunked，busybox httpd 不认，CGI 会读不到 CONTENT_LENGTH
        const headers = Object.assign({}, opts.headers || {});
        if (opts.body !== undefined && headers['Content-Length'] === undefined) {
            headers['Content-Length'] = Buffer.byteLength(opts.body);
        }
        const req = http.request({
            hostname: u.hostname,
            port: u.port,
            path: u.pathname + u.search,
            method: opts.method || 'GET',
            headers,
            timeout: opts.timeout || 20000,
            // busybox httpd 的 CGI 头用裸 LF（真机正常），Node 严格解析器会拒收
            insecureHTTPParser: true,
        }, (res) => {
            const chunks = [];
            res.on('data', (c) => chunks.push(c));
            res.on('end', () => resolve({
                status: res.statusCode,
                headers: res.headers,
                body: Buffer.concat(chunks).toString('utf8'),
            }));
        });
        req.on('timeout', () => req.destroy(new Error('timeout ' + url)));
        req.on('error', reject);
        if (opts.body !== undefined) req.write(opts.body);
        req.end();
    });
}

async function waitFor(fn, timeout, label) {
    const end = Date.now() + timeout;
    while (Date.now() < end) {
        try {
            if (await fn()) return true;
        } catch (e) { /* 继续等 */ }
        await sleep(200);
    }
    throw new Error('timeout waiting for ' + label);
}

async function waitPortClosed(port, timeout) {
    await waitFor(async () => {
        try {
            await request('http://127.0.0.1:' + port + '/', { timeout: 500 });
            return false;
        } catch (e) {
            return true;
        }
    }, timeout, 'bridge port close');
}

async function waitForBridge(base) {
    await waitFor(async () => (await request(base + '/')).status === 200, 30000, 'bridge');
}

function execRaw(bridgePort, cmd) {
    return request('http://127.0.0.1:' + bridgePort + '/__exec', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ cmd }),
    }).then((r) => JSON.parse(r.body));
}

function execSub(bridgePort, sub, stdin) {
    let cmd = "sh '/x/action.sh' " + sub;
    if (stdin !== undefined) {
        const tag = 'SVCHUB_EOF_' + Math.random().toString(36).slice(2, 10);
        cmd += " <<'" + tag + "'\n" + stdin + "\n" + tag;
    }
    return execRaw(bridgePort, cmd);
}

async function execJson(bridgePort, sub, stdin) {
    const r = await execSub(bridgePort, sub, stdin);
    try {
        return JSON.parse(r.stdout);
    } catch (e) {
        return null;
    }
}

function kv(obj) {
    return Object.keys(obj).map((k) => k + '=' + Buffer.from(String(obj[k]), 'utf8').toString('base64')).join('\n');
}

function sq(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'";
}

function cookieFrom(res) {
    const list = res.headers['set-cookie'] || [];
    for (const c of list) {
        const m = /^SVC_SESS=([^;]+)/.exec(c);
        if (m) return m[1];
    }
    return '';
}

function parseJson(text) {
    try {
        return JSON.parse(text);
    } catch (e) {
        return null;
    }
}

async function startSandbox() {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'svchub-smoke-'));
    const bridgePort = await freePort();
    const webPort = await freePort();
    const child = spawn(NODE, [MOCK,
        '--sandbox-root', root,
        '--bridge-port', String(bridgePort),
        '--web-port', String(webPort)], { stdio: ['ignore', 'pipe', 'pipe'] });
    const sandbox = path.join(root, 'modules', 'SvcHub');
    const ctx = {
        root,
        sandbox,
        files: path.join(sandbox, 'files'),
        home: path.join(sandbox, 'files', 'home'),
        bridgePort,
        webPort,
        base: 'http://127.0.0.1:' + bridgePort,
        ext: 'http://127.0.0.1:' + webPort,
        child,
        log: '',
    };
    child.stdout.on('data', (d) => { ctx.log += d; });
    child.stderr.on('data', (d) => { ctx.log += d; });
    try {
        await waitForBridge(ctx.base);
    } catch (e) {
        child.kill();
        throw e;
    }
    return ctx;
}

async function stopSandbox(ctx) {
    try { ctx.child.kill(); } catch (e) { /* 忽略 */ }
    try { await waitPortClosed(ctx.bridgePort, 5000); } catch (e) { /* 交给 stop 清理 */ }
    spawnSync(NODE, [MOCK, 'stop',
        '--sandbox-root', ctx.root,
        '--bridge-port', String(ctx.bridgePort)], { stdio: 'ignore' });
    // Windows 上进程退出后文件句柄可能短暂占用，重试删除
    for (let i = 0; i < 10; i++) {
        try {
            fs.rmSync(ctx.root, { recursive: true, force: true });
            return;
        } catch (e) {
            await sleep(200);
        }
    }
    console.log('WARN 临时沙盒未删除: ' + ctx.root);
}

async function testPageAndStatus(ctx) {
    const page = await request(ctx.base + '/');
    eq('page status', 200, page.status);
    ok('page injects ksu shim', page.body.includes('window.ksu'));

    let st = null;
    await waitFor(async () => {
        st = await execJson(ctx.bridgePort, 'status');
        return !!(st && st.termux_services.some((x) => x.name === 'demo-termux' && x.status === 'running'));
    }, 20000, 'supervisor patrol');

    ok('status json', !!st);
    ok('status boot_id', !!(st && st.boot_id));
    ok('status server_dir', !!(st && typeof st.server_dir === 'string'));
    ok('status service arrays', !!(st && Array.isArray(st.termux_services) && Array.isArray(st.binary_services)));
    ok('status root flags', !!(st && st.termux_services.every((x) => typeof x.root === 'boolean') && st.binary_services.every((x) => x.root === true)));
    ok('status auto flags', !!(st && st.termux_services.concat(st.binary_services).every((x) => (x.auto === 'true' || x.auto === 'false') && !('cmd' in x))));

    // 资源占用：运行中服务按进程组聚合；MSYS pgrp 语义失真，兜底仅统计 leader 自身，数值可为 0
    const us = await execJson(ctx.bridgePort, 'svcusage');
    ok('svcusage json', !!(us && Array.isArray(us.services)));
    ok('svcusage lists running svc', !!(us && us.services.some((s) => s.name === 'demo-termux' && s.type === 'termux')));
    ok('svcusage fields', !!(us && us.services.every((s) => typeof s.pid === 'number' && typeof s.cpu === 'string' && typeof s.ram === 'number')));

    // 服务详情：命令 + 运行时长按需查询；MSYS /proc 基准失真数值可为 0，仅校验字段类型
    const up = await execJson(ctx.bridgePort, 'svcdetail demo-termux');
    ok('svcdetail json', !!(up && typeof up.uptime === 'number' && typeof up.cmd === 'string' && up.cmd.length > 0));
    const upBad = await execJson(ctx.bridgePort, 'svcdetail no-such-svc');
    ok('svcdetail unknown svc', !!(upBad && upBad.uptime === 0 && upBad.cmd === ''));
}

async function testBinListCache(ctx) {
    const cacheDir = path.join(ctx.sandbox, 'run', 'cache');
    fs.mkdirSync(cacheDir, { recursive: true });
    fs.writeFileSync(path.join(cacheDir, 'source.json'), '[{"name":"demo","repo":"o/r","asset":"demo-{ver}.tar.gz","mode":"unzip"}]\n');
    const r = await execJson(ctx.bridgePort, 'binlist');
    ok('binlist cache read', !!(r && r.success === true && r.cached === true && Array.isArray(r.list) && r.list[0] && r.list[0].name === 'demo'), JSON.stringify(r));
    const rt = await execJson(ctx.bridgePort, 'binlist runtime');
    ok('binlist runtime empty cache', !!(rt && rt.success === true && rt.cached === false && Array.isArray(rt.list) && rt.list.length === 0), JSON.stringify(rt));
    const st = await execJson(ctx.bridgePort, 'binliststatus');
    ok('binliststatus idle', !!(st && st.success === true && st.running === false && st.state === 'idle'), JSON.stringify(st));
    const stRt = await execJson(ctx.bridgePort, 'binliststatus runtime');
    ok('binliststatus runtime idle', !!(stRt && stRt.success === true && stRt.running === false && stRt.state === 'idle'), JSON.stringify(stRt));
}

async function testSettings(ctx) {
    const gs = await execJson(ctx.bridgePort, 'getsettings');
    eq('getsettings key count', 20, gs ? Object.keys(gs).length : 0);
    ok('getsettings hides secrets', !!(gs && !('webui_password_hash' in gs) && !('webui_token' in gs)));
    eq('getsettings webui_enabled', '1', gs && gs.webui_enabled);
    const ws = await execJson(ctx.bridgePort, 'webuistatus');
    ok('webuistatus', !!(ws && ws.success === true && ws.enabled === '1' && typeof ws.port === 'number'), JSON.stringify(ws));
    ok('webuistatus must change', !!(ws && ws.must_change_password === true), JSON.stringify(ws));
    // 仍是默认密码：管理器通道开启外部访问被拒绝（外部已在运行，不受影响）
    const en = await execJson(ctx.bridgePort, 'webuistart');
    ok('enable blocked by default password', !!(en && en.success === false), JSON.stringify(en));

    // 值里故意放一行设置键名：验证不会被当成下一键的边界
    const boot = 'echo "a b"\nwifi_service_enabled=1\nprintf \'%s\\n\' x';
    let r = await execJson(ctx.bridgePort, 'savesettings', kv({ boot_commands: boot, sleep_interval: '600' }));
    ok('savesettings ok', !!(r && r.success === true), JSON.stringify(r));
    const gs2 = await execJson(ctx.bridgePort, 'getsettings');
    eq('boot_commands roundtrip', boot, gs2 && gs2.boot_commands);
    eq('next setting not shifted', '0', gs2 && gs2.wifi_service_enabled);
    eq('sleep_interval roundtrip', '600', gs2 && gs2.sleep_interval);

    const conf = fs.readFileSync(path.join(ctx.sandbox, 'config', 'setting.conf'), 'utf8');
    const bootLine = conf.split(/\r?\n/).find((l) => l.startsWith('boot_commands=')) || '';
    ok('boot_commands stored escaped', bootLine.indexOf('\\n') >= 0);
        eq('setting.conf key count', 23, conf.split(/\r?\n/).filter((l) => /^[a-z_]+=/.test(l)).length);

    let e = await execJson(ctx.bridgePort, 'savesettings', kv({ nope: 'x' }));
    ok('unknown key rejected', !!(e && e.success === false));
    e = await execJson(ctx.bridgePort, 'savesettings', kv({ sleep_interval: 'abc' }));
    ok('bad interval rejected', !!(e && e.success === false));
    e = await execJson(ctx.bridgePort, 'savesettings', kv({ schedule_enabled: '1', schedule_stop: '08:00', schedule_start: '08:00' }));
    ok('same schedule rejected', !!(e && e.success === false));
    e = await execJson(ctx.bridgePort, 'savesettings', kv({ wifi_service_names: 'bad name' }));
    ok('bad name list rejected', !!(e && e.success === false), JSON.stringify(e));
    const gs3 = await execJson(ctx.bridgePort, 'getsettings');
    eq('failed save not persisted', '600', gs3 && gs3.sleep_interval);

    r = await execJson(ctx.bridgePort, 'savesettings', kv({ language: 'en' }));
    ok('language switch to en', !!(r && r.success === true));
    e = await execJson(ctx.bridgePort, 'savesettings', kv({ nope: 'x' }));
    eq('english error text', 'Unknown config key', e && e.error);
    r = await execJson(ctx.bridgePort, 'savesettings', kv({ language: 'zh' }));
    ok('language restore to zh', !!(r && r.success === true));
}

async function testServiceLifecycle(ctx) {
    let r = await execJson(ctx.bridgePort, 'start termux termux-idle');
    ok('start service', !!(r && r.success === true), JSON.stringify(r));
    const pidf = path.join(ctx.sandbox, 'run', 'termux-idle.pid');
    const logf = path.join(ctx.sandbox, 'log', 'termux-idle.log');
    await waitFor(() => fs.existsSync(pidf), 5000, 'pid file');
    ok('pid file created', fs.existsSync(pidf));
    ok('service log created', fs.existsSync(logf));
    const st = await execJson(ctx.bridgePort, 'status');
    ok('status reports running', !!(st && st.termux_services.some((x) => x.name === 'termux-idle' && x.status === 'running')));
    r = await execJson(ctx.bridgePort, 'stop termux-idle');
    ok('stop service', !!(r && r.success === true));
    ok('pid file removed', !fs.existsSync(pidf));
    ok('service log removed', !fs.existsSync(logf));
}

async function testServicesConfig(ctx) {
    const termRows = 'svc-a|80|my note|true|echo a \\x7c tr a b|echo end \\x7c tee /dev/null|\nsvc-b|||false|echo b||';
    let r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: termRows }));
    ok('saveservices ok', !!(r && r.success === true), JSON.stringify(r));
    const svcs = await execJson(ctx.bridgePort, 'getservices');
    eq('termux rows roundtrip', termRows, svcs && svcs.termux_services);
    ok('getservices has both kinds', !!(svcs && typeof svcs.termux_services === 'string' && typeof svcs.binary_services === 'string'));
    ok('getservices includes server_dir', !!(svcs && typeof svcs.server_dir === 'string' && svcs.server_dir.length > 0), JSON.stringify(svcs));
    ok('getservices includes sleep_interval', !!(svcs && /^\d+$/.test(String(svcs.sleep_interval))), JSON.stringify(svcs));
    const svcFile = fs.readFileSync(path.join(ctx.sandbox, 'config', 'services.conf'), 'utf8');
    ok('services marker', svcFile.indexOf('# svc-v1.6.1') === 0);
    ok('pipe escaped in file', svcFile.indexOf('echo end \\x7c tee /dev/null') >= 0 && svcFile.indexOf('echo a \\x7c tr a b') >= 0);
    const e = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: 'bad name|80||true|echo x||' }));
    ok('invalid row rejected with line', !!(e && e.success === false && /第 1 行/.test(e.error)), JSON.stringify(e));
    eq('services file unchanged on reject', svcFile, fs.readFileSync(path.join(ctx.sandbox, 'config', 'services.conf'), 'utf8'));

    // cfg 路径校验
    let badCfg = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: 'cfg-bad|80||true|echo x||../secret' }));
    ok('invalid cfg path rejected with line', !!(badCfg && badCfg.success === false && /第 1 行/.test(badCfg.error)), JSON.stringify(badCfg));

    // 目录浏览 / 读 / 写配置文件：Termux 根为 files，路径相对 files（home/... / usr/...）
    const confDir = path.join(ctx.home, 'conf');
    fs.mkdirSync(path.join(confDir, 'sub'), { recursive: true });
    const confFile = path.join(confDir, 'app.ini');
    fs.writeFileSync(confFile, 'key=old\n');
    const cfgRows = termRows + '\ncfg-svc|8081||false|echo cfg||home/conf/app.ini';
    r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: cfgRows }));
    ok('saveservices with cfg ok', !!(r && r.success === true), JSON.stringify(r));
    const svcs2 = await execJson(ctx.bridgePort, 'getservices');
    eq('termux rows with cfg roundtrip', cfgRows, svcs2 && svcs2.termux_services);
    const st = await execJson(ctx.bridgePort, 'status');
    const cfgSvc = st && st.termux_services.find((x) => x.name === 'cfg-svc');
    eq('status carries cfg', 'home/conf/app.ini', cfgSvc && cfgSvc.cfg);

    const ls = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(Buffer.from('home/conf').toString('base64')));
    ok('cfgls conf entries', !!(ls && ls.path === 'home/conf' && Array.isArray(ls.entries)
        && ls.entries.some((x) => x.name === 'sub' && x.type === 'dir')
        && ls.entries.some((x) => x.name === 'app.ini' && x.type === 'file')), JSON.stringify(ls));
    const lsRoot = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(''));
    ok('cfgls root has home/usr dirs', !!(lsRoot && lsRoot.path === '' && Array.isArray(lsRoot.entries)
        && lsRoot.entries.some((x) => x.name === 'home' && x.type === 'dir')
        && lsRoot.entries.some((x) => x.name === 'usr' && x.type === 'dir')), JSON.stringify(lsRoot));
    const homeLs = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(Buffer.from('home').toString('base64')));
    ok('cfgls home dir', !!(homeLs && homeLs.path === 'home' && homeLs.entries.some((x) => x.name === 'conf' && x.type === 'dir')), JSON.stringify(homeLs));
    const badLs = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(Buffer.from('../').toString('base64')));
    ok('cfgls traversal rejected', !!(badLs && badLs.error), JSON.stringify(badLs));

    const rd = await execJson(ctx.bridgePort, 'cfgread termux cfg-svc');
    eq('cfgread content', 'key=old\n', rd && rd.content ? Buffer.from(rd.content, 'base64').toString('utf8') : null);
    r = await execJson(ctx.bridgePort, 'cfgsave termux cfg-svc', 'content=' + Buffer.from('key=new\n').toString('base64'));
    ok('cfgsave ok', !!(r && r.success === true && r.running === false), JSON.stringify(r));
    eq('cfg file updated', 'key=new\n', fs.readFileSync(confFile, 'utf8'));

    const missRows = cfgRows + '\ncfg-miss|8082||false|echo miss||home/conf/none.ini';
    r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: missRows }));
    const miss = await execJson(ctx.bridgePort, 'cfgread termux cfg-miss');
    ok('cfgread missing error', !!(miss && miss.error), JSON.stringify(miss));
    // 超限文件：读与写均拒绝，不依赖 87KB base64 命令行
    fs.writeFileSync(path.join(confDir, 'big.ini'), Buffer.alloc(65537, 97));
    const bigRows = missRows + '\ncfg-big|8083||false|echo big||home/conf/big.ini';
    r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: bigRows }));
    const bigRd = await execJson(ctx.bridgePort, 'cfgread termux cfg-big');
    ok('cfgread oversize rejected', !!(bigRd && /64KB/.test(bigRd.error || '')), JSON.stringify(bigRd));
    r = await execJson(ctx.bridgePort, 'cfgsave termux cfg-big', 'content=' + Buffer.from('x').toString('base64'));
    ok('cfgsave oversize rejected', !!(r && r.success === false && /64KB/.test(r.error)), JSON.stringify(r));
    eq('cfg file unchanged after reject', 'key=new\n', fs.readFileSync(confFile, 'utf8'));

    // home 外配置（如 nginx/mysql）：仍限制在 files 内
    const nginxDir = path.join(ctx.files, 'usr', 'etc', 'nginx');
    fs.mkdirSync(nginxDir, { recursive: true });
    const nginxFile = path.join(nginxDir, 'nginx.conf');
    fs.writeFileSync(nginxFile, 'worker_processes 1;\n');
    const usrRows = bigRows + '\ncfg-usr|8084||false|echo usr||usr/etc/nginx/nginx.conf';
    r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: usrRows }));
    ok('saveservices usr cfg ok', !!(r && r.success === true), JSON.stringify(r));
    const usrLs = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(Buffer.from('usr/etc/nginx').toString('base64')));
    ok('cfgls usr nginx dir', !!(usrLs && usrLs.path === 'usr/etc/nginx' && usrLs.entries.some((x) => x.name === 'nginx.conf')), JSON.stringify(usrLs));
    const usrRd = await execJson(ctx.bridgePort, 'cfgread termux cfg-usr');
    eq('cfgread usr content', 'worker_processes 1;\n', usrRd && usrRd.content ? Buffer.from(usrRd.content, 'base64').toString('utf8') : null);
    r = await execJson(ctx.bridgePort, 'cfgsave termux cfg-usr', 'content=' + Buffer.from('worker_processes 2;\n').toString('base64'));
    ok('cfgsave usr ok', !!(r && r.success === true), JSON.stringify(r));
    eq('usr cfg file updated', 'worker_processes 2;\n', fs.readFileSync(nginxFile, 'utf8'));

    // 旧配置路径相对 home：files 下不存在时自动回退 home
    const legacyRows = usrRows + '\ncfg-legacy|8085||false|echo legacy||conf/app.ini';
    r = await execJson(ctx.bridgePort, 'saveservices', kv({ termux_services: legacyRows }));
    ok('saveservices legacy cfg ok', !!(r && r.success === true), JSON.stringify(r));
    const legLs = await execJson(ctx.bridgePort, 'cfgls termux ' + sq(Buffer.from('conf').toString('base64')));
    eq('cfgls legacy path normalized', 'home/conf', legLs && legLs.path);
    const legRd = await execJson(ctx.bridgePort, 'cfgread termux cfg-legacy');
    eq('cfgread legacy content', 'key=new\n', legRd && legRd.content ? Buffer.from(legRd.content, 'base64').toString('utf8') : null);
}

async function testUpdates(ctx) {
    // 条目 CRUD：保存 → 读回 → 校验 → 删除
    const rows = 'memos|usememos/memos|memos_{ver}_linux_arm64.tar.gz|./memos/memos|unzip||v0.30.9|version|v0.31.0';
    let r = await execJson(ctx.bridgePort, 'saveupdates', kv({ update_entries: rows }));
    ok('saveupdates ok', !!(r && r.success === true), JSON.stringify(r));
    const gu = await execJson(ctx.bridgePort, 'getupdates');
    ok('getupdates returns items', !!(gu && gu.success === true && Array.isArray(gu.items) && gu.items.length === 1), JSON.stringify(gu));
    eq('update entry name', 'memos', gu && gu.items[0] && gu.items[0].name);
    eq('update entry repo', 'usememos/memos', gu && gu.items[0] && gu.items[0].repo);
    eq('update entry ins_ver', 'v0.30.9', gu && gu.items[0] && gu.items[0].ins_ver);
    eq('update entry vercmd', 'version', gu && gu.items[0] && gu.items[0].vercmd);
    eq('update entry update_ver', 'v0.31.0', gu && gu.items[0] && gu.items[0].update_ver);
    eq('update entry has_update persisted', true, gu && gu.items[0] && gu.items[0].has_update);
    const gsRef = await execJson(ctx.bridgePort, 'getsettings');
    const gf = await execJson(ctx.bridgePort, 'getfunc');
    ok('getfunc success shape', !!(gf && gf.success === true && gf.settings && Array.isArray(gf.items) && typeof gf.termux_services === 'string' && typeof gf.binary_services === 'string'), JSON.stringify(gf));
    eq('getfunc settings equals getsettings', JSON.stringify(gsRef), JSON.stringify(gf && gf.settings));
    eq('getfunc items equal getupdates', JSON.stringify(gu && gu.items), JSON.stringify(gf && gf.items));
    ok('getfunc hides secrets', !!(gf && gf.settings && !('webui_password_hash' in gf.settings) && !('webui_token' in gf.settings) && !('webui_password_default' in gf.settings)));
    const upConf = fs.readFileSync(path.join(ctx.sandbox, 'config', 'update.conf'), 'utf8');
    ok('update.conf written', upConf.indexOf('usememos/memos') >= 0);

    // 非法条目整单拒绝（repo 格式错）
    let e = await execJson(ctx.bridgePort, 'saveupdates', kv({ update_entries: 'bad|notarepo|f.zip|p|unzip||' }));
    ok('invalid update row rejected', !!(e && e.success === false && /第 1 行/.test(e.error)), JSON.stringify(e));
    eq('update file unchanged on reject', upConf, fs.readFileSync(path.join(ctx.sandbox, 'config', 'update.conf'), 'utf8'));

    // 关联不存在的二进制服务时拒绝
    e = await execJson(ctx.bridgePort, 'saveupdates', kv({ update_entries: 'm2|usememos/memos|f.zip|p|unzip|nosuchsvc|' }));
    ok('missing linked service rejected', !!(e && e.success === false && /不存在/.test(e.error)), JSON.stringify(e));

    // 版本查询命令含管道符：会被当分隔符切成 9 段，必须整单拒绝
    e = await execJson(ctx.bridgePort, 'saveupdates', kv({ update_entries: 'm3|usememos/memos|f.zip|p|unzip|||app --version | head -1' }));
    ok('vercmd pipe rejected', !!(e && e.success === false), JSON.stringify(e));

    // 未知键拒绝
    e = await execJson(ctx.bridgePort, 'saveupdates', kv({ nope: 'x' }));
    ok('unknown update key rejected', !!(e && e.success === false));

    // 检查周期校验
    let s = await execJson(ctx.bridgePort, 'savesettings', kv({ update_check_interval: '3600' }));
    ok('update_check_interval saved', !!(s && s.success === true), JSON.stringify(s));
    const gs = await execJson(ctx.bridgePort, 'getsettings');
    eq('update_check_interval value', '3600', gs && gs.update_check_interval);
    s = await execJson(ctx.bridgePort, 'savesettings', kv({ update_check_interval: '123' }));
    ok('bad update interval rejected', !!(s && s.success === false));
    s = await execJson(ctx.bridgePort, 'savesettings', kv({ update_proxy_prefix: 'ftp://x' }));
    ok('bad proxy prefix rejected', !!(s && s.success === false));
    s = await execJson(ctx.bridgePort, 'savesettings', kv({ update_proxy_prefix: 'https://v4.gh-proxy.org' }));
    ok('proxy prefix saved', !!(s && s.success === true));
    // 末尾无 / 自动补
    const gs3 = await execJson(ctx.bridgePort, 'getsettings');
    eq('proxy prefix trailing slash', 'https://v4.gh-proxy.org/', gs3 && gs3.update_proxy_prefix);

    // 运行状态与停止：空闲时 running=false，无任务时 stop 拒绝
    let st = await execJson(ctx.bridgePort, 'updatestatus');
    ok('updatestatus idle', !!(st && st.success === true && st.running === false), JSON.stringify(st));
    st = await execJson(ctx.bridgePort, 'updatestop');
    ok('updatestop idle rejected', !!(st && st.success === false && /没有正在运行/.test(st.error)), JSON.stringify(st));

    // 更新子命令：条目名走 shell 参数（与前端 sq() 包裹同范式），不是 stdin
    let u = await execJson(ctx.bridgePort, "updateone 'nosuchentry'");
    ok('updateone unknown entry rejected', !!(u && u.success === false && /未找到/.test(u.error)), JSON.stringify(u));
    // 名称不合法（空参数）同样拒绝
    u = await execJson(ctx.bridgePort, 'updateone');
    ok('updateone empty name rejected', !!(u && u.success === false && /名称不合法/.test(u.error)), JSON.stringify(u));

    // 清空条目：空载荷应被接受（前端删光最后一条靠它清空）
    r = await execJson(ctx.bridgePort, 'saveupdates', kv({ update_entries: '' }));
    ok('saveupdates empty accepted', !!(r && r.success === true), JSON.stringify(r));
    const gu2 = await execJson(ctx.bridgePort, 'getupdates');
    eq('update entries cleared', 0, gu2 && gu2.items ? gu2.items.length : -1);

    // updateall 放在清空之后断言：避免冒烟环境对真实仓库触发 20MB 下载
    u = await execJson(ctx.bridgePort, 'updateall');
    ok('updateall accepted', !!(u && u.success === true), JSON.stringify(u));
}

async function testCommands(ctx) {
    let e = await execJson(ctx.bridgePort, 'runcmd', 'rm -rf /');
    ok('dangerous command blocked', !!(e && e.success === false && /拒绝执行/.test(e.error)), JSON.stringify(e));
    e = await execJson(ctx.bridgePort, 'runcmd', 'echo smoke-ok');
    ok('normal command runs', !!(e && e.success === true));
    const runLog = fs.readFileSync(path.join(ctx.sandbox, 'log', 'run_test.log'), 'utf8');
    ok('run command logged', runLog.indexOf('echo smoke-ok') >= 0);
}

async function testExternalAuth(ctx) {
    let res = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
    eq('ext status', 200, res.status);
    const statusJson = parseJson(res.body);
    ok('ext online', !!(statusJson && statusJson.online === true));

    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=getsettings');
    eq('ext unauth', 401, res.status);

    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
        method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=wrong',
    });
    eq('ext wrong password', 401, res.status);

    // 默认密码 admin 登录：会话有效，但业务接口被门禁挡住
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
        method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=admin',
    });
    eq('ext default login', 200, res.status);
    const sess = cookieFrom(res);
    ok('ext session cookie', !!sess);

    const hdr = { 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess };
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=whoami', { headers: hdr });
    eq('ext whoami', 200, res.status);
    const who = parseJson(res.body);
    ok('must change password flag', !!(who && who.must_change_password === true), res.body);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=whoami', { headers: { 'Cookie': 'SVC_SESS=' + sess } });
    eq('ext csrf header required', 401, res.status);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=getsettings', { headers: hdr });
    eq('ext business blocked before change', 403, res.status);

    // 强制改密：旧密码 admin 换新密码
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=webuipasswd', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess },
        body: 'password=' + encodeURIComponent(EXT_PW) + '&old=' + encodeURIComponent('admin'),
    });
    eq('ext forced change', 200, res.status);
    ok('ext forced change ok', !!(parseJson(res.body) && parseJson(res.body).success === true), res.body);

    // 改密清全部会话：旧 Cookie 失效，用新密码回登
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=whoami', { headers: hdr });
    eq('ext old session invalid', 401, res.status);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
        method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=' + encodeURIComponent(EXT_PW),
    });
    eq('ext login new password', 200, res.status);
    const sess2 = cookieFrom(res);
    ok('ext new session cookie', !!sess2);
    const hdr2 = { 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess2 };
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=whoami', { headers: hdr2 });
    const who2 = parseJson(res.body);
    ok('must change flag cleared', !!(who2 && who2.must_change_password === false), res.body);
    // 新密码不允许回设默认值（后端拒绝，前端预检只是 UX）
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=webuipasswd', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess2 },
        body: 'password=admin&old=' + encodeURIComponent(EXT_PW),
    });
    eq('ext re-set default rejected', 200, res.status);
    ok('ext re-set default blocked', !!(parseJson(res.body) && parseJson(res.body).success === false), res.body);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=getsettings', { headers: hdr2 });
    eq('ext getsettings after change', 200, res.status);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=getfunc', { headers: hdr2 });
    eq('ext getfunc after change', 200, res.status);
    const extGf = parseJson(res.body);
    ok('ext getfunc payload', !!(extGf && extGf.success === true && extGf.settings && Array.isArray(extGf.items) && typeof extGf.termux_services === 'string' && typeof extGf.binary_services === 'string'), res.body);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=savesettings', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess2 },
        body: kv({ boot_commands: 'echo ext' }),
    });
    eq('ext savesettings', 200, res.status);
    const saveJson = parseJson(res.body);
    ok('ext savesettings ok', !!(saveJson && saveJson.success === true));
    const ws2 = await execJson(ctx.bridgePort, 'webuistatus');
    ok('manager sees flag cleared', !!(ws2 && ws2.must_change_password === false), JSON.stringify(ws2));
    const extLsRes = await request(ctx.ext + '/cgi-bin/api.cgi?a=cfgls&p1=termux&p2=' + encodeURIComponent(Buffer.from('home/conf').toString('base64')), { headers: hdr2 });
    eq('ext cfgls', 200, extLsRes.status);
    const extLs = parseJson(extLsRes.body);
    ok('ext cfgls entries', !!(extLs && Array.isArray(extLs.entries) && extLs.entries.some((x) => x.name === 'app.ini')), extLsRes.body);
    const extSaveRes = await request(ctx.ext + '/cgi-bin/api.cgi?a=cfgsave&p1=termux&p2=cfg-svc', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest', 'Cookie': 'SVC_SESS=' + sess2 },
        body: 'content=' + Buffer.from('ext=1\n').toString('base64'),
    });
    eq('ext cfgsave', 200, extSaveRes.status);
    const extSave = parseJson(extSaveRes.body);
    ok('ext cfgsave ok', !!(extSave && extSave.success === true), extSaveRes.body);
    eq('ext cfg file updated', 'ext=1\n', fs.readFileSync(path.join(ctx.home, 'conf', 'app.ini'), 'utf8'));
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=logout', { headers: hdr2 });
    eq('ext logout', 200, res.status);
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=whoami', { headers: hdr2 });
    eq('ext logged out', 401, res.status);
}

function clearFailFiles(ctx) {
    const runDir = path.join(ctx.sandbox, 'run');
    for (const f of fs.readdirSync(runDir)) {
        if (f.indexOf('webui_fail_') === 0) fs.rmSync(path.join(runDir, f), { force: true });
    }
}

async function testLoginLock(ctx) {
    clearFailFiles(ctx);
    let res;
    for (let i = 1; i <= 5; i++) {
        res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
            method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=bad',
        });
        eq('lock: attempt ' + i + ' is 401', 401, res.status);
    }
    res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
        method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=bad',
    });
    eq('lock: 6th attempt is 429', 429, res.status);
    ok('lock: Retry-After present', !!res.headers['retry-after']);
    clearFailFiles(ctx);
}

async function testWebuiConf(ctx) {
    const confPath = path.join(ctx.sandbox, 'config', 'web.conf');
    // 自包含：确保外部访问已开且配置复位到干净基线
    const en = await execJson(ctx.bridgePort, 'webuistart');
    ok('webuistart for conf test', !!(en && en.success === true), JSON.stringify(en));
    const reset = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_LISTEN: '127.0.0.1', WEBUI_PORT: String(ctx.webPort), SESS_TTL: '3600' }));
    ok('webuiconfsave reset baseline', !!(reset && reset.success === true), JSON.stringify(reset));
    if (reset && reset.restarted === true) {
        await waitFor(async () => (await request(ctx.ext + '/cgi-bin/api.cgi?a=status')).status === 200, 5000, 'baseline httpd');
    }
    const baseStatus = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
    eq('baseline ext status ready', 200, baseStatus.status);

    let st = await execJson(ctx.bridgePort, 'webuistatus');
    ok('webuistatus exposes web.conf fields', !!(st && st.success === true && typeof st.listen === 'string' && typeof st.sess_ttl === 'number' && typeof st.token_days === 'number' && typeof st.fail_max === 'number' && typeof st.fail_lock === 'number'), JSON.stringify(st));
    eq('webuistatus default listen', '127.0.0.1', st.listen);
    eq('webuistatus default sess_ttl', 3600, st.sess_ttl);

    // 外部直连改访问参数拒绝（403，无需登录态）
    const res0 = await request(ctx.ext + '/cgi-bin/api.cgi?a=webuiconfsave', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Requested-With': 'XMLHttpRequest' },
        body: 'WEBUI_PORT=5556',
    });
    eq('ext webuiconfsave forbidden', 403, res0.status);

    // 非法参数整单拒绝且文件不变
    const before = fs.readFileSync(confPath, 'utf8');
    const badCases = [
        ['port 0', { WEBUI_PORT: '0' }],
        ['port too large', { WEBUI_PORT: '70000' }],
        ['port overflow string', { WEBUI_PORT: '999999999999999999999' }],
        ['port leading zero', { WEBUI_PORT: '08080' }],
        ['port leading zero simple', { WEBUI_PORT: '05555' }],
        ['listen bad ip', { WEBUI_LISTEN: '256.1.1.1' }],
        ['listen injection', { WEBUI_LISTEN: '127.0.0.1 -p 80' }],
        ['listen leading zero segment', { WEBUI_LISTEN: '127.0.0.01' }],
        ['sess too short', { SESS_TTL: '10' }],
        ['sess below one hour', { SESS_TTL: '3599' }],
        ['sess over one week', { SESS_TTL: '604801' }],
        ['sess leading zero octal', { SESS_TTL: '03600' }],
        ['sess leading zero with 8', { SESS_TTL: '080' }],
        ['token days too large', { TOKEN_DAYS: '999' }],
        ['token days leading zero', { TOKEN_DAYS: '08' }],
        ['fail_max zero', { FAIL_MAX: '0' }],
        ['fail_max leading zero', { FAIL_MAX: '05' }],
        ['fail_lock too short', { FAIL_LOCK: '1' }],
        ['fail_lock leading zero', { FAIL_LOCK: '080' }],
        ['unknown key', { NOPE: '1' }],
    ];
    let noRollback = true;
    for (const [label, payload] of badCases) {
        const r = await execJson(ctx.bridgePort, 'webuiconfsave', kv(payload));
        ok('webuiconfsave rejects ' + label, !!(r && r.success === false), JSON.stringify(r));
        if (r && 'rolled_back' in r) noRollback = false;
    }
    ok('webuiconfsave rejects without rolled_back', noRollback);
    eq('web.conf unchanged on rejects', before, fs.readFileSync(confPath, 'utf8'));
    st = await execJson(ctx.bridgePort, 'webuistatus');
    ok('webuistatus still 3600 after leading zero rejects', !!(st && st.success === true && st.sess_ttl === 3600), JSON.stringify(st));

    // 仅改登录策略参数：不重启 httpd，CGI 立即按新 FAIL_MAX=2 锁定
    let r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ FAIL_MAX: '2', FAIL_LOCK: '60', SESS_TTL: '7200', TOKEN_DAYS: '7' }));
    ok('webuiconfsave policy saved without restart', !!(r && r.success === true && r.restarted === false), JSON.stringify(r));
    clearFailFiles(ctx);
    for (let i = 1; i <= 2; i++) {
        const res = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
            method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=bad',
        });
        eq('custom FAIL_MAX attempt ' + i + ' is 401', 401, res.status);
    }
    const locked = await request(ctx.ext + '/cgi-bin/api.cgi?a=login', {
        method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=bad',
    });
    eq('custom FAIL_MAX 3rd attempt is 429', 429, locked.status);
    clearFailFiles(ctx);

    // 正常边界：一周会话有效期与缺键沿用原值
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ SESS_TTL: '604800' }));
    ok('webuiconfsave week sess_ttl ok', !!(r && r.success === true && r.restarted === false), JSON.stringify(r));
    ok('web.conf sess_ttl=604800', fs.readFileSync(confPath, 'utf8').indexOf('SESS_TTL=604800') >= 0);
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ SESS_TTL: '5400' }));
    ok('webuiconfsave 90min sess_ttl ok', !!(r && r.success === true && r.restarted === false), JSON.stringify(r));
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ FAIL_MAX: '5' }));
    ok('webuiconfsave omitted keys kept', !!(r && r.success === true && r.restarted === false), JSON.stringify(r));
    ok('web.conf keeps omitted SESS_TTL=5400', fs.readFileSync(confPath, 'utf8').indexOf('SESS_TTL=5400') >= 0);
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ SESS_TTL: '3600' }));
    ok('webuiconfsave restore sess_ttl ok', !!(r && r.success === true), JSON.stringify(r));

    // 改端口：开关开启中自动重启 httpd 到新端口，旧端口关闭
    const newPort = await freePort();
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(newPort) }));
    ok('webuiconfsave port restart ok', !!(r && r.success === true && r.restarted === true), JSON.stringify(r));
    st = await execJson(ctx.bridgePort, 'webuistatus');
    eq('webuistatus reports new port', newPort, st && st.port);
    const moved = await request('http://127.0.0.1:' + newPort + '/cgi-bin/api.cgi?a=status');
    eq('httpd listening on new port', 200, moved.status);
    let oldClosed = false;
    try {
        const oldRes = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
        oldClosed = oldRes.status !== 200;
    } catch (e) { oldClosed = true; }
    ok('old port closed after move', oldClosed);

    // 目标端口被外部占用：重启失败自动回滚 web.conf 并恢复当前端口 httpd
    const busySrv = http.createServer((req, res) => { res.statusCode = 404; res.end('occupied'); });
    await new Promise((resolve) => busySrv.listen(0, '127.0.0.1', resolve));
    const busyPort = busySrv.address().port;
    try {
        r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(busyPort) }));
        ok('busy port rejected with rollback', !!(r && r.success === false && r.rolled_back === true), JSON.stringify(r));
        st = await execJson(ctx.bridgePort, 'webuistatus');
        eq('rollback restores port in status', newPort, st && st.port);
        const back = await request('http://127.0.0.1:' + newPort + '/cgi-bin/api.cgi?a=status');
        eq('rollback restores httpd on previous port', 200, back.status);
    } finally {
        await new Promise((resolve) => busySrv.close(resolve));
    }

    // 改回原端口并恢复默认登录策略，避免影响后续用例
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(ctx.webPort) }));
    ok('restore original port ok', !!(r && r.success === true && r.restarted === true), JSON.stringify(r));
    const restored = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
    eq('original ext port serving again', 200, restored.status);
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ SESS_TTL: '3600', TOKEN_DAYS: '30', FAIL_MAX: '5', FAIL_LOCK: '300' }));
    ok('restore policy defaults ok', !!(r && r.success === true), JSON.stringify(r));

    // 恢复默认（6 项 DEFAULT 值，与前端 resetWebuiConf 提交一致）
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(newPort), SESS_TTL: '7200', TOKEN_DAYS: '12', FAIL_MAX: '9', FAIL_LOCK: '120' }));
    ok('pre-reset non-default saved', !!(r && r.success === true), JSON.stringify(r));
    const defPayload = { WEBUI_LISTEN: '127.0.0.1', WEBUI_PORT: '8888', SESS_TTL: '3600', TOKEN_DAYS: '30', FAIL_MAX: '5', FAIL_LOCK: '300' };
    const port8888Free = await new Promise((resolve) => {
        const srv = http.createServer();
        srv.once('error', () => resolve(false));
        srv.listen(8888, '127.0.0.1', () => srv.close(() => resolve(true)));
    });
    r = await execJson(ctx.bridgePort, 'webuiconfsave', kv(defPayload));
    if (port8888Free) {
        ok('reset defaults restarts to 8888', !!(r && r.success === true && r.restarted === true), JSON.stringify(r));
        const c8888 = fs.readFileSync(confPath, 'utf8');
        ok('web.conf reset all 6 defaults', c8888.includes('WEBUI_LISTEN=127.0.0.1') && c8888.includes('WEBUI_PORT=8888') && c8888.includes('SESS_TTL=3600') && c8888.includes('TOKEN_DAYS=30') && c8888.includes('FAIL_MAX=5') && c8888.includes('FAIL_LOCK=300'), c8888);
        const on8888 = await request('http://127.0.0.1:8888/cgi-bin/api.cgi?a=status');
        eq('default port 8888 serving CGI', 200, on8888.status);
        r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(ctx.webPort) }));
        ok('restore sandbox port after 8888 reset', !!(r && r.success === true && r.restarted === true), JSON.stringify(r));
        const backToSandbox = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
        eq('sandbox port restored after 8888 test', 200, backToSandbox.status);
    } else {
        // 8888 被外部占用：恢复默认也应回滚保护旧实例
        ok('reset defaults to busy 8888 rolls back', !!(r && r.success === false && r.rolled_back === true), JSON.stringify(r));
        st = await execJson(ctx.bridgePort, 'webuistatus');
        eq('busy 8888 reset keeps old port', newPort, st && st.port);
        r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(ctx.webPort), SESS_TTL: '3600', TOKEN_DAYS: '30', FAIL_MAX: '5', FAIL_LOCK: '300' }));
        ok('restore sandbox port after busy 8888 rollback', !!(r && r.success === true), JSON.stringify(r));
    }

    // disable 文件存在时不自动重启 httpd（只写盘）
    const disPort = await freePort();
    try {
        fs.writeFileSync(path.join(ctx.sandbox, 'disable'), '');
        r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(disPort) }));
        ok('disable saves port without restart', !!(r && r.success === true && r.restarted === false), JSON.stringify(r));
        ok('disable web.conf has new port', fs.readFileSync(confPath, 'utf8').indexOf('WEBUI_PORT=' + disPort) >= 0);
        const stillOld = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
        eq('disable keeps old httpd serving', 200, stillOld.status);
    } finally {
        fs.rmSync(path.join(ctx.sandbox, 'disable'), { force: true });
    }
    st = await execJson(ctx.bridgePort, 'webuistatus');
    if (st && st.port !== ctx.webPort) {
        r = await execJson(ctx.bridgePort, 'webuiconfsave', kv({ WEBUI_PORT: String(ctx.webPort) }));
        ok('restore port after disable test', !!(r && r.success === true && r.restarted === true), JSON.stringify(r));
    }
    const reEn = await execJson(ctx.bridgePort, 'webuistart');
    ok('webuistart after disable test', !!(reEn && reEn.success === true), JSON.stringify(reEn));
    const reStatus = await request(ctx.ext + '/cgi-bin/api.cgi?a=status');
    eq('ext status after disable test', 200, reStatus.status);
    ok('web.conf port restored to ctx.webPort', fs.readFileSync(confPath, 'utf8').indexOf('WEBUI_PORT=' + ctx.webPort) >= 0);
}

async function testDisable(ctx) {
    await execJson(ctx.bridgePort, 'stop supervisor');
    fs.writeFileSync(path.join(ctx.sandbox, 'disable'), '');
    await execRaw(ctx.bridgePort, 'sh service.sh');
    const pidf = path.join(ctx.sandbox, 'run', 'supervisor.pid');
    await waitFor(() => !fs.existsSync(pidf), 2000, 'supervisor pid removed');
    ok('disable skips supervisor', !fs.existsSync(pidf));
    fs.rmSync(path.join(ctx.sandbox, 'disable'), { force: true });
}

async function main() {
    let ctx = null;
    try {
        ctx = await startSandbox();
        // 顺序固定（见文件头）：启停用例必须在服务配置用例之前。
        await testPageAndStatus(ctx);
        await testBinListCache(ctx);
        await testSettings(ctx);
        await testServiceLifecycle(ctx);
        await testServicesConfig(ctx);
        await testUpdates(ctx);
        await testCommands(ctx);
        await testExternalAuth(ctx);
        await testLoginLock(ctx);
        await testWebuiConf(ctx);
        await testDisable(ctx);
    } catch (err) {
        fail++;
        console.log('FAIL smoke: ' + err.message);
        if (ctx && ctx.log) console.log(ctx.log.slice(-4000));
    } finally {
        if (ctx) await stopSandbox(ctx);
        console.log('\nPASS ' + pass + ' / FAIL ' + fail);
        process.exit(fail ? 1 : 0);
    }
}

main();

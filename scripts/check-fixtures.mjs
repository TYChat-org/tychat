// 测试夹具（测试用副本）与正式文件一致性校验。
//
// 目的：拆仓后子仓只带夹具、不再带 examples/sdk 原件；拆仓前用本脚本防止夹具副本漂移。
// - 夹具缺失 → 失败
// - 正式文件仍在（拆仓前）→ 必须逐字节一致
// - 正式文件已不在本仓（拆仓后）→ 跳过比对
// 用法：node scripts/check-fixtures.mjs
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

const pairs = [
  ['client/tests/fixtures/pingpong/main.cjs', 'examples/ExPlugin/PingPong/main.cjs'],
  ['client/tests/fixtures/sdk/xpr.cjs', 'sdk/node/xpr.cjs'],
  ['server/test/fixtures/PingPong/main.mjs', 'examples/ServerExPlugin/PingPong/main.mjs'],
  [
    'server/test/fixtures/PingPong/server-plugin.json',
    'examples/ServerExPlugin/PingPong/server-plugin.json',
  ],
];

let fail = 0;
let compared = 0;

for (const [fixtureRel, sourceRel] of pairs) {
  const fixture = join(root, fixtureRel);
  const source = join(root, sourceRel);
  if (!existsSync(fixture)) {
    console.error(`FAIL 缺夹具: ${fixtureRel}`);
    fail++;
    continue;
  }
  if (!existsSync(source)) {
    console.log(`skip 源文件不在本仓（拆仓后正常）: ${fixtureRel}`);
    continue;
  }
  compared++;
  const a = readFileSync(fixture);
  const b = readFileSync(source);
  if (!a.equals(b)) {
    console.error(`FAIL 夹具与正式文件不一致: ${fixtureRel} != ${sourceRel}`);
    fail++;
  } else {
    console.log(`ok   ${fixtureRel} == ${sourceRel}`);
  }
}

if (fail > 0) {
  console.error(`check-fixtures: ${fail} 失败`);
  process.exit(1);
}
console.log(`check-fixtures: ${compared} 组一致，0 失败`);

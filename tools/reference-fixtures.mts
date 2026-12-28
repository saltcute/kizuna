/**
 * Golden vectors for the Swift port, computed by the reference repo's own TypeScript.
 *
 *   cd <a copy of VMCAxisCorrection with `npm ci` done>
 *   npx tsx <kizuna>/tools/reference-fixtures.mts "$PWD" > \
 *     <kizuna>/KizunaCore/Tests/KizunaCoreTests/Fixtures/reference.json
 */
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const src = join(process.argv[2] ?? '.', 'packages/bridge/src');
const load = (p: string) => import(pathToFileURL(join(src, p)).href);
const { eulerToQuat, quatToEuler } = await load('math/euler.ts');
const { buildFrame, correct, makeCorrector, phoneOffset, R_STRAIGHT } = await load('math/frame.ts');
const { mul: mulMat, mulVec, transpose } = await load('math/mat3.ts');
const { fromAxisAngle, mul, toMat3 } = await load('math/quat.ts');
const { TurnAxisCollector } = await load('math/turnAxis.ts');
const { applyFaceProfile, buildFaceProfile } = await load('math/face.ts');
const { canonicalToVtsHead } = await load('protocols/vts.ts');
const { encodeBundle } = await load('protocols/osc.ts');
const { normalize } = await load('math/vec.ts');

// Seeded, so re-running gives the same file.
let seed = 42;
const rand = (lo: number, hi: number) => {
  seed = (seed * 1664525 + 1013904223) % 4294967296;
  return lo + (seed / 4294967296) * (hi - lo);
};
const vec = (r: number) => [rand(-r, r), rand(-r, r), rand(-r, r)];
const euler = (r: number) => ({ yaw: rand(-r, r), pitch: rand(-r, r), roll: rand(-r, r) });
const offsetR = (yaw: number, pitch: number, roll: number) => {
  const d = Math.PI / 180;
  const q = mul(
    mul(fromAxisAngle([0, 1, 0], yaw * d), fromAxisAngle([1, 0, 0], pitch * d)),
    fromAxisAngle([0, 0, 1], roll * d),
  );
  return mulMat(toMat3(q), R_STRAIGHT);
};
const times = <T>(n: number, f: () => T): T[] => Array.from({ length: n }, f);

const corrections = times(40, () => {
  const placement = {
    R: offsetR(rand(-70, 70), rand(-30, 30), rand(-20, 20)),
    p0: [rand(-0.2, 0.2), rand(-0.2, 0.2), rand(0.3, 0.8)],
    h0: eulerToQuat(euler(35)),
    turnAxis: normalize([rand(-0.3, 0.3), 1, rand(-0.3, 0.3)]),
  };
  const leanPitchPer10cm = rand(-4, 4);
  const pos = [rand(-0.3, 0.3), rand(-0.3, 0.3), rand(0.2, 0.9)];
  const rot = eulerToQuat(euler(50));
  const out = correct(makeCorrector(placement, { leanPitchPerMetre: leanPitchPer10cm * 10 }), pos, rot);
  return {
    placement, leanPitchPer10cm, pos, rot,
    userPos: out.userPos, phonePos: out.phonePos, phoneRot: out.phoneRot,
    euler: quatToEuler(out.phoneRot),
    vts: canonicalToVtsHead({ pos: out.phonePos, rot: quatToEuler(out.phoneRot) }),
    phoneOffset: phoneOffset(placement.R),
  };
});

// The reference has no gravity: it assumes a level phone and a forward direction from the lean.
// Both agree with gravity when the lean itself is level, so these cases lean level.
const frames = times(20, () => {
  const R = offsetR(rand(-60, 60), rand(-25, 25), 0);
  const rest = [rand(-0.1, 0.1), rand(-0.1, 0.1), rand(0.4, 0.7)];
  const step = mulVec(transpose(R), [0, 0, rand(0.07, 0.2)]);
  const lean = rest.map((v, i) => v + step[i]);
  const res = buildFrame(rest, lean, null, { minLeanDistance: 0.06 });
  return { rest, lean, up: mulVec(transpose(R), [0, 1, 0]), R: res.R };
});

const turns = times(10, () => {
  const axis = normalize([rand(-0.4, 0.4), 1, rand(-0.4, 0.4)]);
  const c = new TurnAxisCollector(20);
  const deltas = Array.from({ length: 61 }, (_, i) => {
    const wobble = eulerToQuat({ yaw: 0, pitch: rand(-1, 1), roll: rand(-1, 1) });
    return mul(fromAxisAngle(axis, (rand(28, 32) * Math.PI / 180) * Math.sin((2 * Math.PI * i) / 60)), wobble);
  });
  for (const d of deltas) c.push(d);
  return { deltas, result: c.result(), coverage: c.coverage() };
});

const rest = { eyeBlinkLeft: 0.18, eyeBlinkRight: 0.2, eyeWideLeft: 0.07, mouthSmileLeft: 0.22, jawOpen: 0.04, eyeLookOutLeft: 0.3 };
const max = { eyeBlinkLeft: 0.81, eyeBlinkRight: 0.74, eyeWideLeft: 0.46 };
const profile = buildFaceProfile(rest, max, { eyesClosed: true, eyesWide: true }, '2026-01-01T00:00:00.000Z');
const faces = times(20, () => {
  const raw = Object.fromEntries(Object.keys(rest).map((k) => [k, rand(0, 1)]));
  return { raw, out: applyFaceProfile(profile, raw) };
});

const osc = encodeBundle([
  { address: '/VMC/Ext/OK', args: [{ int: 1 }] },
  { address: '/VMC/Ext/Blend/Val', args: ['EyeBlinkLeft', 0.5] },
  { address: '/VMC/Ext/Blend/Apply', args: [] },
  { address: '/VMC/Ext/Bone/Pos', args: ['Head', 0, 0, 0, 0.1, -0.2, 0.3, 0.9] },
]).toString('base64');

console.log(JSON.stringify({ corrections, frames, turns, face: { rest, max, profile, cases: faces }, osc }));

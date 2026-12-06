# 绘图页用户自定义函数：`f(x)=e^x` 被当成 `f·x`

> **本文回答一个问题：绘图页里 `f(x)=e^x` 为什么画不出来，以及怎么在不动引擎的前提下修好。**
> 分工：[`ui/PLOT.md`](ui/PLOT.md) 讲绘图页的既有结构，[`engine/INPUT.md`](engine/INPUT.md)
> 讲引擎的输入归一化规则；本文只讲这一条缺陷的取证、更正与补丁，不重复两边的口径。
>
> 起因：一份前端缺陷报告的第 ④ 条，结论是"`f(x)` 被识别成 `f*(x)`，插号在引擎
> `to_engine_expr`，UI 侧替换即可解决"。
> 我按 [`FRONTEND-FIXES.md`](FRONTEND-FIXES.md) 的做法**没有采信**，而是重跑了一遍引擎探针
> 与共享模块：**结论成立，但有三处必须修正**，其中两处会让原方案直接失效。
> 本文 = 取证 → 更正 → 可粘贴补丁 → 验收判据。
>
> **状态：待实施。** 代码未落地，补丁按 B 面（`MF_UI/`）的可直接粘贴形式给出。
> 实施完成后本文应并入 [`FRONTEND-FIXES.md`](FRONTEND-FIXES.md) 或删除
> （见 [AGENTS.md](../AGENTS.md) §5.4「修完就删」）。
>
> **引用约定**：以符号名（`parseExpr` / `normOne` / `MathField` 的 `onInput`）为准；
> `file:line` 只作快速定位，行号会随改动漂移（见 §10 第 4 条）。

---

## 0. 一句话

`f(x)=e^x` 在**输入那一刻**就被引擎归一化成 `f*(x)=e^x` 写进了行数据，之后 `parseExpr`
认不出这是函数定义、把 `f` 当成未绑定符号，引擎返回全 `null`，**曲线静默消失且不报任何错**。
要修必须同时改三层：**输入归一化**、**表达式解析**、**送引擎前的调用展开**。

---

## 1. 取证（4 条实测）

时间：本轮会话，产物：`MF_Mathematics/build/bin/Release/`（`mf_mathematics.dll` 3.4 MB，
`probe_call.exe`，`git status` 对 `MF_Mathematics` 为 0 改动，即 HEAD 源码构建）。

### 1.1 引擎确实把未知标识符后的 `(` 当隐式乘法

```powershell
$P = "MF_Mathematics\build\bin\Release\probe_call.exe"
& $P to_engine_expr '{"expr":"f(x)"}'
& $P to_engine_expr '{"expr":"f(x)=e^x"}'
& $P to_engine_expr '{"expr":"sin(x)"}'
& $P to_engine_expr '{"expr":"central"}'
```

```
{"isError":false,"value":{"changed":true, "expr":"f*(x)",     "notes":["隐式乘法已写成显式…"]}}
{"isError":false,"value":{"changed":true, "expr":"f*(x)=e^x", "notes":["隐式乘法已写成显式…"]}}
{"isError":false,"value":{"changed":false,"expr":"sin(x)",    "notes":[]}}
{"isError":false,"value":{"changed":true, "expr":"c*e*n*t*r*a*l", "notes":["隐式乘法已写成显式…"]}}
```

**已知函数名不插，未知标识符插。** 规则本身在 [`math_input.h`](../MF_Mathematics/math_input.h)
的 `implicit_multiplication`：`字母 → (` 且该字母不是函数名 → 插 `*`（`x(x+1)` 依赖它，
所以这条规则**不能改**）。

### 1.2 插号点不止 `prepare.js`：引擎每次求值都会插

```
free_symbols_of "(f(x))-(e^x)"  →  {"symbolic":true,"symbols":["f","x"]}
```

如果引擎把 `f(x)` 当作未知函数调用，自由符号应当只有 `x`；返回 `["f","x"]` 说明
**求值路径自己就把 `f(` 归一成了 `f*(`**（`api_helpers.h` 的 `get_string` 对所有表达式键
都走 `normalize_expr_arg`）。所以"只修 `prepare.js`"不成立。

### 1.3 关键：行文本在**输入那一刻**就被污染

绘图表达式列表的每一行都是 `MathField`，其 `onValueChange` 落库的**已经是引擎归一化后的文本**：

```
MF_UI/MFMath.UI.React/src/plot/ExpressionList.tsx:158-163
    <MathField value={row.text}
               onValueChange={(v) => update(row.id, { text: v })} />

MF_UI/MFMath.UI.React/src/components/MathField.tsx:69
    const eng = toEngineExpr(latex);        // ← prepare.js 的引擎版归一化
    cbs.current.onValueChange?.(eng);
```

即用户敲下 `f(x)=e^x` 的瞬间，`row.text` 已经变成 `f*(x)=e^x`。**这是原方案会失效的原因**：
后面 `parseExpr` 再怎么识别 `name(arg)=body` 都匹配不上——源码里已经没有 `f(` 了。

### 1.4 实际症状是"静默空白"，不是"画成 f·x"

```
expr_eval_grid      "(f(x))-(e^x)" vars={}  →  {"isError":false,"value":[null,null,…]}   全 null
expr_eval_vars_batch "f(x)"        vars={}  →  {"isError":false,"value":[null,null,null]} 全 null
```

`f` 未绑定 → 该点值为 NaN → JSON 序列化成 `null`（`json.hpp` 把 NaN 与 ±∞ 一律写成 null）
→ 曲线整条消失，状态行**一个字都不报**。所以原报告里"兜底不静默"这一条不是锦上添花，
**它是这个 bug 今天唯一能被用户看见的入口**。

### 1.5 与原报告的四点出入

| # | 原报告 | 实测/更正 |
| --- | --- | --- |
| 1 | 「插号在引擎 `to_engine_expr`（`prepare.js:65-97`）」 | **不完整**。引擎在**求值路径**也会插（§1.2），且行文本在 MathField 那一步就被改写（§1.3）。`prepare.js` 只是其中一个插号点 |
| 2 | 「改法两层，`parseExpr` + 调用替换」 | **不够**。缺了 L1（输入层），因为 `row.text` 到手时已是 `f*(x)=e^x`，`parseDefinition` 匹配不到 |
| 3 | 「被识别成 f·x」 | 更严重：连 `f·x` 都画不出来，是**全 null 的静默空白**（§1.4） |
| 4 | 「顺带消掉凭空多一个 f 滑块」 | **复现不出来**。见下 |

**关于"f 滑块"**：把 `plotMath.js` 直接加载进 node 跑（`plotMath.js` 是无依赖 ESM）：

```js
{"input":"f(x)=e^x","type":"implicit","body":"(f(x))-(e^x)","params":[]}
{"input":"f(x)",    "type":"explicit","body":"f(x)",        "params":[]}
```

`params` 已经是空数组——`extractParams` 对**被调用**的标识符（`isCall === true`）直接跳过
（[`plotMath.js:75-76`](../MF_UI/MFMath.UI.Vue/src/lib/plot/plotMath.js#L75-L76)）；参数也只来自
`parseExpr(...).params`（`PlotPage.tsx:132-139`），全仓库没有把引擎 `free_symbols_of` 结果
转成滑块的地方。**按 [AGENTS.md](../AGENTS.md) §5.3，这条要单独复现再定性**（产品缺陷 / 判据错 / 环境），
本文按"未复现"处理。修完之后无论是否存在，都不会再有 `f` 参数。

---

## 2. 根因链

```
① MathLive 输入 → prepare.toEngineExpr → 引擎 to_engine_expr
       "f(x)=e^x"  ──────────────→  "f*(x)=e^x"          ← row.text 当场被污染
② parseExpr 认不出定义 → 落到"隐式方程"分支
       body = "(f*(x))-(e^x)"
③ 引擎求值再归一化一次 →  f*x - e^x，而 f 没有取值
④ expr_eval_grid 返回全 null（isError:false） → 曲线静默消失
```

---

## 3. 方案：三层，全部在 B 面，不动引擎

| 层 | 位置 | 作用 |
| --- | --- | --- |
| **L1 输入层** | [`prepare.js:88-93`](../MF_UI/MFMath.UI.Vue/src/lib/plot/prepare.js#L88-L93) `normOne` | 段内出现"未知标识符紧跟 `(`"时**不做**引擎归一化 → `row.text` 保住 `f(x)` |
| **L2 模型层** | `plotMath.js` + 新文件 `lib/plot/userFn.js` | `type:"definition"`、收集定义、展开调用、`params` 从 body 取 |
| **L3 接线层** | 4 个文件 16 处 `parseExpr(` → `resolveExpr(` | 送引擎前 `f(expr)` 已替换成 body；未定义调用转成行内错误 |

### 3.1 为什么不动引擎

1. **插号规则本身是对的**：`x(x+1)`、`2x`、`x²` 全靠它；宽松化会连带打断合法输入，
   而 `math_input.h` 里"函数名一律补全括号""`/` 右侧整体作分母"等规则与之耦合。
2. **"用户自定义函数"是语言级能力**：要动 `math_input.h`（词法层要知道哪些标识符是函数）
   与 `symbolic_util.h`（`safe_solve` 的黑名单按打印文本判前缀，新增函数类型会引入新的
   崩溃面），并要过 `ctest` 16 套件 + 2180 条准确性用例。收益/风险比不划算。
3. **UI 侧能给出等价体验**：定义与展开都是纯文本操作，不需要符号化简（引擎会再规范化）。

---

## 4. 补丁

### 4.1 L1 · `MF_UI/MFMath.UI.Vue/src/lib/plot/prepare.js`

```js
import { engineCall } from "../bridge.js";
import { isKnownName } from "./plotMath.js";        // ← 新增 import

/* 段内若有"未知标识符紧跟 ("，说明是**用户函数调用**或笔误；这两种情况插 * 都是错的：
 *   f(x)      → f*(x)              （用户定义函数，会被当成 f·x）
 *   mistke(x) → m*i*s*t*k*e*(x)    （笔误该报错，而不是变成一个乘积）
 * 不归一化不会退化：求值时引擎自己仍会补隐式乘号（x(x+1) 照旧可用）。 */
function hasUnknownCall(s) {
  const re = /([A-Za-z_][A-Za-z0-9_]*)\s*\(/g;
  let m;
  while ((m = re.exec(s)) !== null) if (!isKnownName(m[1])) return true;
  return false;
}

const normOne = (s) => {
  if (isBareWord(s)) return s;
  if (hasUnknownCall(s)) return s;                 // ← 新增这一行
  const r = engineCall("to_engine_expr", { expr: s });
  return (r && !r.isError && r.value && typeof r.value.expr === "string") ? r.value.expr : s;
};
```

> 与既有的 `isBareWord` 是同一动机，注释可合并成一句：
> **引擎的隐式乘法只对已知函数名才安全。**
> `x(x+1)` 这类合法写法被跳过也不会退化——引擎求值时仍会归一化。

### 4.2 L2 · 新文件 `MF_UI/MFMath.UI.Vue/src/lib/plot/userFn.js`

```js
/**
 * userFn.js — 用户自定义函数（f(x)=e^x）的定义收集与调用展开。
 *
 * 为什么必须在前端做：引擎把"未知标识符紧跟 ("一律当隐式乘法（f(x) → f*(x)），
 * 而这条规则是 x(x+1) 这类合法写法依赖的，不能改。所以送引擎前必须让 f( 消失。
 * 展开是**纯文本替换**，不做数学化简 —— 引擎那边会再规范化一次。
 */
"use strict";
import { isKnownName } from "./plotMath.js";

const IDENT_START = /[A-Za-z_]/;
const IDENT_CHAR = /[A-Za-z0-9_]/;

/** 解析定义行 f(x)=body。不是定义返回 null。 */
export function parseDefinition(text) {
  const t = String(text || "").trim();
  const m = t.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)\s*=\s*([^=<>≤≥]+)$/);
  if (!m) return null;
  const name = m[1], arg = m[2], body = m[3].trim();
  if (!body) return null;
  if (name === arg) return { name, arg, body, error: `形参与函数名不能相同：${name}` };
  if (isKnownName(name)) return { name, arg, body, error: `${name} 是内置函数/常量，不能重定义` };
  return { name, arg, body, error: null };
}

/** 从行文本收集定义（后定义覆盖前定义，与 Desmos 一致）。 */
export function collectDefs(texts) {
  const defs = new Map();
  for (const t of texts) {
    const d = parseDefinition(t);
    if (d && !d.error) defs.set(d.name, d);
  }
  return defs;
}

const isAtomic = (s) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(s) || /^\d+(\.\d+)?$/.test(s);

/** s[open] === '('，返回配对 ')' 的下标；不配对返回 -1。 */
function matchParen(s, open) {
  let depth = 0;
  for (let i = open; i < s.length; i++) {
    if (s[i] === "(") depth++;
    else if (s[i] === ")" && --depth === 0) return i;
  }
  return -1;
}

/** 只替换**完整标识符**等于 name 的出现（不碰 xsinx 里的 x）。 */
function replaceIdent(body, name, replacement) {
  let out = "", i = 0;
  while (i < body.length) {
    if (IDENT_START.test(body[i]) && (i === 0 || !IDENT_CHAR.test(body[i - 1]))) {
      let j = i + 1;
      while (j < body.length && IDENT_CHAR.test(body[j])) j++;
      const w = body.slice(i, j);
      out += w === name ? replacement : w;
      i = j;
      continue;
    }
    out += body[i++];
  }
  return out;
}

/** 单遍展开（可递归处理实参里的调用）。 */
function expandOnce(src, defs) {
  let out = "", i = 0;
  while (i < src.length) {
    const c = src[i];
    if (IDENT_START.test(c) && (i === 0 || !IDENT_CHAR.test(src[i - 1]))) {
      let j = i + 1;
      while (j < src.length && IDENT_CHAR.test(src[j])) j++;
      const name = src.slice(i, j);
      let k = j;
      while (k < src.length && /\s/.test(src[k])) k++;
      const d = defs.get(name);
      if (d && src[k] === "(") {
        const close = matchParen(src, k);
        if (close < 0) return { text: src, error: `括号不匹配：${name}(…)` };
        const arg = expandOnce(src.slice(k + 1, close), defs);
        if (arg.error) return { text: src, error: arg.error };
        // ⚠ 实参整体加括号：f(a+1) 代入 x^2 必须是 (a+1)^2，不是 a+1^2
        const wrapped = isAtomic(arg.text.trim()) ? arg.text.trim() : `(${arg.text})`;
        out += `(${replaceIdent(d.body, d.arg, wrapped)})`;
        i = close + 1;
        continue;
      }
      out += name;
      i = j;
      continue;
    }
    out += c;
    i++;
  }
  return { text: out, error: null };
}

/** 展开全部用户函数调用。不动点迭代 + 层数上限，兼顾"定义嵌套"与"循环定义"。 */
export function expandCalls(input, defs, opts = {}) {
  const maxDepth = opts.maxDepth ?? 8;
  const src = String(input ?? "");
  if (!defs || defs.size === 0) return { text: src, error: null };
  let cur = src;
  for (let depth = 0; depth < maxDepth; depth++) {
    const r = expandOnce(cur, defs);
    if (r.error) return { text: src, error: r.error };
    if (r.text === cur) return { text: cur, error: null };   // 不动点
    cur = r.text;
  }
  return { text: src, error: `函数展开层数过深（>${maxDepth}），疑似循环定义` };
}

/** 展开后仍存在的"未定义但被当函数调用"标识符。 */
export function findUndefinedCalls(text, defs) {
  const bad = [];
  const s = String(text ?? "");
  const re = /([A-Za-z_][A-Za-z0-9_]*)\s*\(/g;
  let m;
  while ((m = re.exec(s)) !== null) {
    const n = m[1];
    if (!isKnownName(n) && !(defs && defs.has(n)) && !bad.includes(n)) bad.push(n);
  }
  return bad;
}
```

### 4.3 L2 · `MF_UI/MFMath.UI.Vue/src/lib/plot/plotMath.js` 三处改动

**(1) 导出 `isKnownName`**（`KNOWN` 目前是模块私有，`prepare.js`/`userFn.js` 都要用）：

```js
export function isKnownName(name) { return KNOWN.has(String(name)); }
```

**(2) 在 `parseExpr` 里加定义分支**——必须在 `①` 参数方程之后、`②` 带等号分支**之前**，
否则 `f(x)=e^x` 会被 `②` 当成隐式方程：

```js
  // ⓪ 用户函数定义 f(x)=body —— 必须先于等式分支
  const def = parseDefinition(text);
  if (def) {
    if (def.error) return { ...base, type: "definition", valid: false, error: def.error };
    return {
      ...base,
      type: "definition",
      valid: true,
      var: def.arg,
      fnName: def.name,          // 供页面跳过绘制 / 图例显示
      argName: def.arg,
      body: toEngineExpr(def.body),
      // 参数从 body 取并排除形参：f(x)=ax^2 → ["a"]；f(x)=e^x → []
      params: extractParams(def.body, [def.arg]).filter((n) => n !== def.name),
    };
  }
```

> `plotMath.js` 顶部需要 `import { parseDefinition } from "./userFn.js";`，
> 而 `userFn.js` 又要 `import { isKnownName } from "./plotMath.js";` —— **ESM 循环依赖在这里是安全的**
> （两边都只在函数体内使用对方的导出，不在模块顶层求值）。若想避开循环依赖，
> 把 `KNOWN` 拆到 `lib/plot/knownNames.js`，两边都从那里 import（更干净，推荐）。

**(3) 新增 `resolveExpr`——页面唯一入口**：

```js
/**
 * parseExpr + 用户函数展开。页面应当用它，而不是 parseExpr。
 * 展开发生在送引擎**之前**，所以引擎永远收不到裸 f(。
 */
export function resolveExpr(raw, defs) {
  const p = parseExpr(raw);
  if (!p.valid || p.type === "definition") return p;
  if (!defs || defs.size === 0) return p;

  const out = { ...p };
  for (const f of ["body", "radius", "xsExpr", "ysExpr", "boundary"]) {
    if (typeof out[f] === "string" && out[f]) {
      const r = expandCalls(out[f], defs);
      if (r.error) return { ...out, valid: false, error: r.error };
      out[f] = r.text;
    }
  }
  // 兜底：展开后仍有未定义函数调用 → 明确报错，而不是让引擎静默返回全 null
  const probe = out.body || out.radius || out.xsExpr || out.ysExpr || out.boundary || "";
  const bad = findUndefinedCalls(probe, defs);
  if (bad.length) {
    return { ...out, valid: false, error: `未定义的函数 ${bad[0]}（可用 ${bad[0]}(x)=… 定义）` };
  }
  out.params = (p.params || []).filter((n) => !defs.has(n));   // 已定义的函数名不是参数
  return out;
}
```

### 4.4 L3 · 调用点清单（16 处）

| 文件 | 行 | 改法 |
| --- | --- | --- |
| `plot/PlotCanvas.tsx` | 268 / 365 / 381 | 顶部 `const defs = useMemo(() => collectDefs(curves.map(c => c.text)), [curves])`，三处改 `resolveExpr(c.text, defs)` |
| `plot/PlotPage.tsx` | 135 / 221 / 242 / 258 / 295 / 312 / 430 / 449 | `defs` 由 `rows` 算；**135 行（`paramNames`）必须一起改**，否则参数集合与绘制用的表达式不一致 |
| `plot/usePlotSampling.ts` | 117 | 传入 `defs`；或改为接收已解析好的 `ParsedExpr`（更彻底，改动面更大） |
| `plot/PlotView.vue`（Vue 壳） | 94 / 188 / 291 | 同上，Vue 用 `computed` 算 `defs` |

另外两处**不走 `parseExpr`**、自己拼 body 的页面也要在前面加 `expandCalls`：

- `plot/Plot3DPage.tsx:43`（`toEngineExpr(body)`）
- `plot/PlotVectorPage.tsx`（`dxBody` / `dyBody`）

**渲染上补一条**：`type === "definition"` 的行**跳过绘制**（现在它被当成隐式方程参与等值线扫描，
白算一遍还画不出东西），图例显示 `f(x)=e^x`。

---

## 5. 五个必须注意的正确性细节

| 坑 | 正确做法 | 反例 / 后果 |
| --- | --- | --- |
| **代入不加括号** | 实参非原子就整体加括号 | `f(x)=x^2`、`f(a+1)` → `a+1^2`（= a+1，错） |
| **用正则配括号** | 必须扫描配平 | `f((x+1)(x-1))`、`f(g(x))` 会被 `[^)]*` 截断 |
| **标识符边界** | 只在"整词"上匹配 | `af(x)` 被当成 `a` + `f(x)` |
| **循环定义** | 不动点迭代 + 层数上限 8 | `f(x)=f(x-1)` 无限展开卡死渲染进程 |
| **重定义内置名** | `sin(x)=x` 直接报错 | 否则定义表与 `isKnownName` 冲突，后续所有 `sin(` 都会被替换 |

---

## 6. 需要现在就定的语义

| 议题 | 建议 | 理由 |
| --- | --- | --- |
| 定义的作用顺序 | **顺序无关**（先扫全部行收集，再解析） | 符合"先写曲线、后补定义"的习惯 |
| 重名定义 | **后定义覆盖前定义** | 与 Desmos 一致 |
| 定义的作用范围 | **仅本页**（2D/3D/向量场各自独立） | 跨页共享的收益远小于"为什么 3D 页多了个 f"的困惑 |
| 定义行本身 | 不绘制，不进参数扫描 | 它是声明，不是曲线 |
| 定义里含自由参数 | `f(x)=ax^2` → `a` 进滑块 | 与 Desmos 一致 |

---

## 7. 验收

### 7.1 纯 node 单测（不需要浏览器，钉住 L2 的算法）

```powershell
$js = @'
import fs from "node:fs";
const load = async (p) => {
  const src = fs.readFileSync(p, "utf8");
  return import("data:text/javascript;base64," + Buffer.from(src).toString("base64"));
};
const u = await load(String.raw`...\MF_UI\MFMath.UI.Vue\src\lib\plot\userFn.js`);
const defs = u.collectDefs(["f(x)=x^2", "g(x)=sin(x)"]);
for (const src of ["f(2)", "f(a+1)", "g(x)+1", "f(g(x))", "h(x)"]) {
  const r = u.expandCalls(src, defs);
  console.log(src, "→", JSON.stringify(r), "未定义:", JSON.stringify(u.findUndefinedCalls(r.text, defs)));
}
'@
$js | node --input-type=module -
```

必须满足：`f(2)` → `((2)^2)`；`f(a+1)` → `(((a+1))^2)`（括号不可省）；
`f(g(x))` → 嵌套展开成 `(sin(x))^2` 形态；`h(x)` 的 `findUndefinedCalls` 返回 `["h"]`。

### 7.2 前端自检与构建（[AGENTS.md](../AGENTS.md) B 面验收命令）

```powershell
npm run check       --prefix MF_UI/MFMath.UI.Vue      # types + 引擎签名 + UI 自检
npm run build       --prefix MF_UI/MFMath.UI.Vue
npm run check:types --prefix MF_UI/MFMath.UI.React
```

### 7.3 端到端新增一条（建议命名 `cdp-plot-fn`）

两行：`f(x)=x^2` 与 `y=f(2)`，断言：

1. 第二行画出曲线且采样值 `y ≈ 4`（用画布已有的采样读数）；
2. `window.__mfPlot` 暴露的参数列表里**没有 `f`**；
3. 删掉定义行后，第二行状态行出现含 `未定义的函数 f` 的文字，**而不是一片空白**。

### 7.4 回归（一个都不能变）

`2x`、`x(x+1)`、`(x+1)(x-1)`、`1/2x`、`πx`、`sin x`、`central`（计算页关键词段）。

其中 `1/2x` 必须仍是 `1/(2x)`（= 0.125 @x=4）——[`plotMath.js:31-38`](../MF_UI/MFMath.UI.Vue/src/lib/plot/plotMath.js#L31-L38)
记录了这条历史教训：本地插 `*` 曾让三个页面画出不同的函数。

---

## 8. 边界与"不做"

- **多参数用户函数** `f(x,y)=…`：不做。需要引擎级语言能力（C 面），本方案的正则与单形参替换都不适用。
- **分段定义** `f(x)=x if x>0 else …`：不做，同上。
- **递归定义** `f(x)=f(x-1)`：**只报错不求解**（`expandCalls` 的层数上限兜住）。
- **定义跨页面共享**：不做（§6）。
- **引擎级用户函数**：留作 C 面独立立项，需要在 `math_input.h` 的标识符分类里加入"用户函数名"这一维。

---

## 9. 跨面与状态

- 改动全部在 **B 面**：`MF_UI/MFMath.UI.Vue/src/lib/plot/` 是 `@shared`，React 通过
  `MF_UI/MFMath.UI.React/vite.config.ts` 的 `alias: { "@shared": "../MFMath.UI.Vue/src/lib" }` 共用，
  **一份修改同时覆盖两份 UI**（这正是 [AGENTS.md](../AGENTS.md) §5.2 警告过的取证陷阱：
  只 grep 一个工程会以为没人调）。
- **`MF_Mathematics/` 零改动** → `ctest` 16/16 与 `probe_call list_functions` 的 `count == 424` 不受影响。
- 提交信息按 §3 写：`fix(ui,plot): 用户自定义函数 f(x)=… 被引擎当成隐式乘法 —— 定义行在输入时就被归一化成 f*(x)`，
  正文点名 §1 的四条证据与影响面（Vue + React 共用 `@shared`）。

---

## 10. 本文未验证 / 需要确认

1. **"凭空多一个 f 滑块"**：按 §1.5 未复现（`params` 测得为 `[]`）。需要一份具体的复现步骤
   （哪个页面、哪个输入、滑块在参数面板还是预览面板）再定性。
2. **MathLive 的 `insertLatex` 路径**（`MathField.tsx:49`、`:89`，数学键盘插入符号）与 `input` 事件
   走的是同一个 `toEngineExpr`，因此 L1 应当同时覆盖两条；**我没有在真实宿主里点过键盘验证**。
3. **3D / 向量场页**自己拼 body，未逐个确认它们是否还有别的归一化入口；
   实施时需要各跑一次 §7.3 的等价断言。
4. 文中行号取自当前树，实施前请以 `grep` 结果为准（本仓库历史上出现过
   `Select-String` 与 `Get-Content` 行号不一致，见 [`FRONTEND-FIXES.md`](FRONTEND-FIXES.md) §1 末尾）。

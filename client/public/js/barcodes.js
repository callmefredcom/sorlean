// Drawing a barcode as SVG: EAN-13, UPC-A, EAN-8 and Code 128. Which symbology a code uses, and whether its check digit
// is right, is the database's call (catalog.barcode_symbology, returned by the labels action); this module only turns a
// code and its symbology into bars. SVG keeps the bars sharp at any print size.

const L = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"];
const G = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"];
const R = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"];
const PARITY = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"];

// Code 128: the bar/space widths of each symbol value 0..106 (106 = stop)
const C128 = ["212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213", "221312", "231212", "112232", "122132", "122231",
  "113222", "123122", "123221", "223211", "221132", "221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211", "212123",
  "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313", "231113", "231311", "112133", "112331", "132131", "113123", "113321",
  "133121", "313121", "211331", "231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111", "314111", "221411", "431111",
  "111224", "111422", "121124", "121421", "141122", "141221", "112214", "112412", "122114", "122411", "142112", "142211", "241211", "221114", "413111", "241112",
  "134111", "111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141", "214121", "412121", "111143", "111341", "131141",
  "114113", "114311", "411113", "411311", "113141", "114131", "311141", "411131", "211412", "211214", "211232", "2331112"];

/** EAN-13 / UPC-A (as EAN-13 with a leading 0) / EAN-8 bits: "1" = bar module. */
function eanBits(code, kind) {
  if (kind === "upca") code = "0" + code;
  if (kind === "ean8") {
    return "101" + [...code.slice(0, 4)].map((d) => L[d]).join("") + "01010" + [...code.slice(4)].map((d) => R[d]).join("") + "101";
  }
  const parity = PARITY[code[0]];
  return "101" + [...code.slice(1, 7)].map((d, i) => (parity[i] === "L" ? L : G)[d]).join("") + "01010" + [...code.slice(7)].map((d) => R[d]).join("") + "101";
}

/** Code 128 bits: subset C for long runs of digits (denser), subset B otherwise. */
function code128Bits(text) {
  const vals = [];
  let i = 0, set = null;
  const digitsAhead = (k) => { let n = 0; while (k + n < text.length && /\d/.test(text[k + n])) n++; return n; };
  while (i < text.length) {
    const run = digitsAhead(i);
    if (run >= 4 || (set === "C" && run >= 2)) {
      if (set !== "C") { vals.push(set === null ? 105 : 99); set = "C"; }
      vals.push(Number(text.slice(i, i + 2))); i += 2;
    } else {
      if (set !== "B") { vals.push(set === null ? 104 : 100); set = "B"; }
      const c = text.charCodeAt(i);
      vals.push(c - 32); i += 1;
    }
  }
  const check = vals.reduce((sum, v, k) => sum + v * (k === 0 ? 1 : k), 0) % 103;
  vals.push(check, 106);
  return vals.map((v) => [...C128[v]].map((w, k) => (k % 2 === 0 ? "1" : "0").repeat(Number(w))).join("")).join("");
}

/**
 * barcodeSvg(code, symbology, {height, text}) -> <svg> element, or null when the code cannot be drawn.
 * The width is in modules (one module = one viewBox unit), with the quiet zones the symbology needs.
 */
export function barcodeSvg(code, symbology, { height = 50, text = true } = {}) {
  if (!code || !symbology) return null;
  let bits;
  try {
    if (["ean13", "upca", "ean8"].includes(symbology)) bits = eanBits(code, symbology);
    else if (symbology === "code128") bits = code128Bits(code);
    else return null;
  } catch { return null; }
  const quiet = symbology === "code128" ? 10 : symbology === "ean13" || symbology === "upca" ? 11 : 7;
  const width = bits.length + quiet * 2;
  const NS = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(NS, "svg");
  const textH = text ? 9 : 0;
  svg.setAttribute("viewBox", `0 0 ${width} ${height + textH}`);
  svg.setAttribute("preserveAspectRatio", "none");
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-label", `Barcode ${code}`);
  svg.setAttribute("shape-rendering", "crispEdges");
  // one rectangle per run of bars
  let d = "";
  for (let x = 0; x < bits.length;) {
    if (bits[x] === "1") { let w = 1; while (bits[x + w] === "1") w++; d += `M${x + quiet} 0h${w}v${height}h-${w}z`; x += w; } else x++;
  }
  const bg = document.createElementNS(NS, "rect");
  bg.setAttribute("width", width); bg.setAttribute("height", height + textH); bg.setAttribute("fill", "#fff");
  const path = document.createElementNS(NS, "path");
  path.setAttribute("d", d); path.setAttribute("fill", "#000");
  svg.append(bg, path);
  if (text) {
    const t = document.createElementNS(NS, "text");
    t.setAttribute("x", width / 2); t.setAttribute("y", height + textH - 1.5); t.setAttribute("text-anchor", "middle");
    t.setAttribute("font-size", "8"); t.setAttribute("font-family", "ui-monospace, Menlo, monospace"); t.setAttribute("fill", "#000");
    t.textContent = code;
    svg.append(t);
  }
  return svg;
}

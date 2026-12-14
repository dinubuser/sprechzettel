// Lese-Logik, übertragen aus PrompterCore (iPhone- und Mac-App).
(function (global) {
  const normalize = w => w.toLowerCase().replaceAll('ß', 'ss').replace(/[^\p{L}\p{N}]/gu, '');
  const words = text => text.split(/\s+/).map(normalize).filter(Boolean);

  function tokenize(script) {
    const tokens = [];
    for (const paragraph of script.split('\n').map(p => p.trim()).filter(Boolean)) {
      let first = true;
      // Alles in [eckigen Klammern] ist eine Regieanweisung: sichtbar, aber nicht gesprochen.
      for (const raw of paragraph.match(/\[[^\]]*\]|[^\s\[]+|\[/g)) {
        if (raw.length > 1 && raw.startsWith('[') && raw.endsWith(']')) {
          const inhalt = raw.slice(1, -1).trim();
          const pause = /^pause\s*(\d+)?/i.exec(inhalt);
          tokens.push({ text: inhalt, norm: '', cue: true, pause: pause ? Math.min(60, Number(pause[1] || 2)) : 0, paragraphStart: first });
          first = false;
          continue;
        }
        const norm = normalize(raw);
        if (!norm && !first && tokens.length) { tokens[tokens.length - 1].text += ' ' + raw; continue; }
        tokens.push({ text: raw, norm, paragraphStart: first });
        first = false;
      }
    }
    return tokens;
  }

  function levenshtein(a, b) {
    let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
    for (let i = 1; i <= a.length; i++) {
      const cur = [i];
      for (let j = 1; j <= b.length; j++)
        cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      prev = cur;
    }
    return prev[b.length];
  }

  function similar(a, b) {
    if (!a || !b) return false;
    if (a === b) return true;
    const min = Math.min(a.length, b.length);
    if (min >= 4 && (a.startsWith(b) || b.startsWith(a))) return true;
    return min >= 5 && Math.abs(a.length - b.length) <= 1 && levenshtein(a, b) <= 1;
  }

  // Bewegt sich nie rückwärts und sucht nur ein kurzes Stück voraus.
  function advance(script, position, spoken, window = 30) {
    const tail = spoken.slice(-4);
    if (!tail.length || position >= script.length) return position;
    let best = null;
    for (let j = position; j < Math.min(script.length, position + window); j++) {
      let k = 0;
      while (k < tail.length && j - k >= 0 && similar(script[j - k], tail[tail.length - 1 - k])) k++;
      const jump = j - position;
      const enough = k >= 3 || (k === 2 && jump <= 3) || (k === 1 && jump === 0);
      if (enough && k > (best ? best.k : 0)) best = { j, k };
    }
    return best ? Math.max(position, best.j + 1) : position;
  }

  // Markdown in Sprechtext verwandeln. [Regieanweisungen] bleiben stehen.
  function ausMarkdown(md) {
    return md
      .replace(/^﻿/, '').replace(/\r\n?/g, '\n')
      .replace(/^---\n[\s\S]*?\n---\n/, '')                 // Kopfdaten (Obsidian)
      .replace(/<!--[\s\S]*?-->/g, '')
      .replace(/^```.*$/gm, '')
      .replace(/!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\)/g, '') // Bilder
      .replace(/\[\[(?:[^\]|]*\|)?([^\]]*)\]\]/g, '$1')     // [[Wikilink]]
      .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')              // [Link](Adresse)
      .replace(/^[ \t]{0,3}(#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+(\[[ xX]\][ \t]+)?|\d+\.[ \t]+)/gm, '')
      .replace(/^\s*([-*_]\s*){3,}$/gm, '')                 // Trennlinien
      .replace(/(\*\*|__|~~|==|`)/g, '')
      .replace(/(^|[\s(])[*_]([^*_\n]+)[*_](?=$|[\s.,;:!?)])/gm, '$1$2')
      .replace(/\n{3,}/g, '\n\n').trim();
  }

  const api = { normalize, words, tokenize, advance, ausMarkdown };
  if (typeof module !== 'undefined') module.exports = api; else global.Matcher = api;
})(this);

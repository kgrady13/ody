/// Functions run in the page with `Runtime.callFunctionOn` or `Runtime.evaluate`.
enum CDPScripts {
    /// Called on the target with the action's name. Answers the viewport point to act at, or why it can't, as
    /// Playwright's actionability checks do: attached, visible, enabled, editable for fill, and for pointer actions
    /// in view after scrolling and not covered at that point. A hidden checkbox or radio hands over to its label.
    static let actionable = #"""
        function(action) {
          const pointer = action === 'click' || action === 'hover';
          const describe = (e) => {
            let s = '<' + e.localName + (e.id ? '#' + e.id : '');
            if (!e.id && typeof e.className === 'string' && e.className.trim())
              s += '.' + e.className.trim().split(/\s+/).slice(0, 2).join('.');
            const t = (e.getAttribute('aria-label') || e.innerText || e.value || '').trim().replace(/\s+/g, ' ');
            return s + '>' + (t ? ' "' + t.slice(0, 40) + '"' : '');
          };
          const shown = (e) => {
            if (!e.checkVisibility({ visibilityProperty: true })) return false;
            const r = e.getBoundingClientRect();
            return r.width > 0 && r.height > 0;
          };
          const within = (outer, node) => {
            for (let n = node; n; n = n.parentNode || n.host) if (n === outer) return true;
            return false;
          };
          let el = this.nodeType === 1 ? this : this.parentElement;
          if (!el || !el.isConnected) return { error: 'is no longer in the page', fatal: true };
          if (action === 'click' || action === 'fill')
            if (el.matches(':disabled') || el.closest('[aria-disabled="true"]')) return { error: 'is disabled' };
          if (action === 'fill') {
            const types = ['checkbox', 'radio', 'button', 'submit', 'reset', 'file', 'image', 'hidden'];
            const field = el.localName === 'textarea' || (el.localName === 'input' && !types.includes(el.type));
            if (!field && !el.isContentEditable)
              return { error: el.localName === 'select' ? 'is a <select>; use select()' : 'is not a text field', fatal: true };
            if (field && el.readOnly) return { error: 'is read-only' };
          }
          const labels = el.labels ? [...el.labels] : [];
          if (pointer && !shown(el)) el = labels.find(shown) || el;
          if (!shown(el)) return { error: 'is hidden' };
          if (!pointer) {
            if (action === 'scroll') el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
            return {};
          }
          if (el.scrollIntoViewIfNeeded) el.scrollIntoViewIfNeeded(true);
          else el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
          const accepts = (hit) =>
            hit && (within(el, hit) || labels.some((l) => within(l, hit)) || (hit.control && hit.control === el));
          let win = el.ownerDocument.defaultView;
          const r = el.getBoundingClientRect();
          const left = Math.max(r.left, 0), right = Math.min(r.right, win.innerWidth);
          const top = Math.max(r.top, 0), bottom = Math.min(r.bottom, win.innerHeight);
          if (right <= left || bottom <= top) return { error: 'is outside the viewport after scrolling' };
          let x = (left + right) / 2, y = (top + bottom) / 2;
          const hitAt = (doc, x, y) => {
            let hit = doc.elementFromPoint(x, y);
            while (hit && hit.shadowRoot) {
              const inner = hit.shadowRoot.elementFromPoint(x, y);
              if (!inner || inner === hit) break;
              hit = inner;
            }
            return hit;
          };
          const hit = hitAt(el.ownerDocument, x, y);
          if (!accepts(hit)) return { error: hit ? 'is covered by ' + describe(hit) : 'is not hit at its center' };
          for (let frame = win.frameElement; frame; frame = win.frameElement) {
            const fr = frame.getBoundingClientRect(), style = getComputedStyle(frame);
            x += fr.left + frame.clientLeft + parseFloat(style.paddingLeft);
            y += fr.top + frame.clientTop + parseFloat(style.paddingTop);
            win = frame.ownerDocument.defaultView;
            if (x < 0 || y < 0 || x >= win.innerWidth || y >= win.innerHeight)
              return { error: 'is outside the viewport after scrolling' };
            const outer = hitAt(frame.ownerDocument, x, y);
            if (outer !== frame) return { error: 'is covered by ' + (outer ? describe(outer) : 'nothing hittable') };
          }
          return { x, y };
        }
        """#

    /// Focuses and selects the field's contents so inserted text replaces them; sets the kinds of input that take no
    /// typing directly, through the prototype's setter so frameworks that track `value` see the change.
    static let prepareFill = #"""
        function(text) {
          const el = this;
          el.focus();
          const direct = ['date', 'time', 'datetime-local', 'month', 'week', 'color', 'range'];
          if (el.localName === 'input' && direct.includes(el.type)) {
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, text);
            if (el.value !== text) throw new Error('"' + text + '" is not a valid ' + el.type + ' value');
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            return 'done';
          }
          if (el.isContentEditable) {
            const range = el.ownerDocument.createRange();
            range.selectNodeContents(el);
            const selection = el.ownerDocument.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
          } else {
            el.select();
          }
          return 'selected';
        }
        """#

    static let fieldValue = #"""
        function() {
          return this.isContentEditable ? this.innerText.replace(/\n$/, '') : String(this.value ?? '');
        }
        """#

    static let finishFill = #"""
        function(text) {
          if (!text) this.ownerDocument.execCommand('delete');
          this.dispatchEvent(new Event('change', { bubbles: true }));
        }
        """#

    static let select = #"""
        function(values) {
          const el = this;
          if (el.localName !== 'select') throw new Error('is not a <select>; click its options instead');
          if (el.disabled) throw new Error('is disabled');
          const options = [...el.options];
          const picked = values.map((v) => {
            const option = options.find((o) => o.value === v) || options.find((o) => o.label.trim() === v);
            if (!option) {
              const choices = options.slice(0, 30).map((o) => JSON.stringify(o.value) + (o.label && o.label !== o.value ? ' (' + o.label.trim() + ')' : ''));
              throw new Error('has no option ' + JSON.stringify(v) + '; its options are ' + choices.join(', '));
            }
            return option;
          });
          if (picked.length > 1 && !el.multiple) throw new Error('takes one value, not ' + picked.length);
          for (const o of options) o.selected = picked.includes(o);
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
          return picked.map((o) => o.value);
        }
        """#

    static let checkedState = #"""
        function() {
          const el = this.nodeType === 1 ? this : this.parentElement;
          if (el.localName === 'input' && (el.type === 'checkbox' || el.type === 'radio'))
            return { checked: el.checked, radio: el.type === 'radio' };
          const aria = el.getAttribute('aria-checked') ?? el.getAttribute('aria-pressed');
          if (aria === 'true' || aria === 'false' || aria === 'mixed')
            return { checked: aria === 'true', radio: el.getAttribute('role') === 'radio' };
          return null;
        }
        """#

    /// Scrolls the scrollable box under the viewport's center, or the page, as a wheel there would.
    static let scrollBy = #"""
        (dx, dy) => {
          let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
          const scrolls = (e) => {
            const style = getComputedStyle(e);
            return (dy && /(auto|scroll|overlay)/.test(style.overflowY) && e.scrollHeight > e.clientHeight) ||
              (dx && /(auto|scroll|overlay)/.test(style.overflowX) && e.scrollWidth > e.clientWidth);
          };
          while (el && el !== document.documentElement && el !== document.body && !scrolls(el))
            el = el.parentElement || el.getRootNode().host;
          if (!el || el === document.body) el = document.scrollingElement || document.documentElement;
          el.scrollBy({ left: dx, top: dy, behavior: 'instant' });
        }
        """#

    /// Readable text as light Markdown: headings, list items, links as [text](url) with this site's paths alone, table
    /// rows with pipes.
    static let read = #"""
        (selector, maxLength) => {
          let root;
          if (selector) {
            root = document.querySelector(selector);
            if (!root) throw new Error('no element matches ' + JSON.stringify(selector));
          } else {
            const main = document.querySelector('main, [role=main]') || document.querySelector('article');
            root = main && main.innerText.trim().length > 200 ? main : document.body;
          }
          if (!root) return '';
          const chrome = 'nav, aside, footer, [role=navigation], [role=complementary], [role=contentinfo]';
          const skipChrome = !selector && root === document.body;
          const skipped = new Set(['script', 'style', 'noscript', 'template', 'svg', 'canvas', 'iframe', 'object', 'head']);
          const lines = [];
          let line = '', listDepth = 0;
          const flush = () => {
            const text = line.replace(/\s+/g, ' ').trim();
            if (text && !/^(-|#+)$/.test(text)) lines.push(text);
            line = '';
          };
          const prefix = (p) => { flush(); line = p; };
          const children = (el) => {
            const nodes = el.localName === 'slot' ? el.assignedNodes({ flatten: true }) : (el.shadowRoot || el).childNodes;
            for (const n of nodes) walk(n);
          };
          const walk = (node) => {
            if (node.nodeType === 3) { line += node.data; return; }
            if (node.nodeType !== 1) return;
            const el = node, tag = el.localName;
            if (skipped.has(tag) || el.getAttribute('aria-hidden') === 'true') return;
            if (skipChrome && el !== root && el.matches(chrome)) return;
            if (el.checkVisibility && !el.checkVisibility({ visibilityProperty: true })) return;
            if (tag === 'br') { flush(); return; }
            if (tag === 'img') { if (el.alt) line += ' [image: ' + el.alt + '] '; return; }
            if (tag === 'pre') { flush(); lines.push(el.innerText.replace(/\n+$/, '')); return; }
            if (/^h[1-6]$/.test(tag)) { prefix('#'.repeat(+tag[1]) + ' '); children(el); flush(); return; }
            if (tag === 'li') {
              prefix('  '.repeat(Math.max(listDepth - 1, 0)) + '- ');
              children(el); flush(); return;
            }
            if (tag === 'ul' || tag === 'ol') { flush(); listDepth++; children(el); listDepth--; flush(); return; }
            if (tag === 'a' && el.href && !el.getAttribute('href').startsWith('#') && !el.href.startsWith('javascript:')) {
              const start = line.length;
              children(el);
              const text = line.slice(start).replace(/\s+/g, ' ').trim();
              const href = el.origin === location.origin ? el.href.slice(location.origin.length) : el.href;
              line = line.slice(0, start) + (text ? '[' + text + '](' + href + ')' : '');
              return;
            }
            if (tag === 'tr') { flush(); line = '|'; children(el); flush(); return; }
            if (tag === 'td' || tag === 'th') { children(el); line += ' |'; return; }
            const display = getComputedStyle(el).display;
            const block = !display.startsWith('inline') && display !== 'contents';
            if (block) flush();
            children(el);
            if (block) flush();
          };
          walk(root);
          flush();
          const text = lines.join('\n');
          return text.length > maxLength
            ? text.slice(0, maxLength) + '\n… cut at ' + maxLength + ' of ' + text.length + ' characters; pass a selector or a larger maxLength'
            : text;
        }
        """#

    /// One poll of `waitFor`: which of the asked-for conditions hold now.
    static let waitState = #"""
        (text, selector, url, load) => ({
          text: text == null || (document.body?.innerText ?? '').includes(text),
          selector: selector == null || [...document.querySelectorAll(selector)].some((e) =>
            e.checkVisibility({ visibilityProperty: true }) && e.getClientRects().length > 0),
          url: url == null || location.href.includes(url),
          load: !load || (document.readyState === 'complete' && location.href !== 'about:blank'),
        })
        """#

    /// Arcy's own: a ring that fades around the element an agent acts on, so the user sees where it works.
    static let highlight = #"""
        function () {
          const r = this.getBoundingClientRect(), doc = this.ownerDocument;
          const ring = doc.createElement('arcy-agent-highlight');
          ring.style.cssText = `all: initial; position: fixed; z-index: 2147483647; pointer-events: none;
            left: ${r.left - 4}px; top: ${r.top - 4}px; width: ${r.width + 8}px; height: ${r.height + 8}px;
            border-radius: 8px; background: rgba(255, 107, 74, 0.08);
            box-shadow: 0 0 0 2px rgba(255, 107, 74, 0.95), 0 0 18px 4px rgba(255, 176, 92, 0.45);
            transition: opacity 0.6s ease; opacity: 1;`;
          (doc.body ?? doc.documentElement).appendChild(ring);
          setTimeout(() => { ring.style.opacity = '0'; setTimeout(() => ring.remove(), 650); }, 900);
        }
        """#

    /// Finds the one element a CSS selector names: the element, or how many matched when that isn't one.
    static let querySelector = #"""
        (selector) => {
          const all = document.querySelectorAll(selector);
          return all.length === 1 ? all[0] : all.length;
        }
        """#
}

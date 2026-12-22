// Injected only by scripts/benchmark_light_apps.py into the packaged Debug WebKit window.
window.benchmarkResult = null;
(async app => {
    const el = id => document.getElementById(id);
    const now = () => performance.now();
    const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
    const ready = async test => {
        const start = now();
        while (!test()) {
            if (now() - start > 15000) throw Error('Timed out waiting for result');
            await frame();
        }
    };
    function enter(id, value) {
        el(id).value = value;
        el(id).dispatchEvent(new Event('input', {bubbles: true}));
    }
    function measure(fn) {
        const start = now();
        fn();
        void document.body.offsetHeight;
        return now() - start;
    }
    function check(ok) { if (!ok) throw Error('Unexpected result for ' + app); }
    await frame();
    switch (app) {
    case 'official.diff': {
        const rows = Array.from({length: 2000}, (_, i) => 'row ' + i + ' = ' + i);
        const start = now();
        enter('left', rows.join('\n'));
        enter('right', rows.map((row, i) => i % 2 ? row : row + '0').join('\n'));
        await ready(() => el('mergeButtons').childElementCount === 2000);
        const compared = now() - start;
        await ready(() => el('rightLines').lastElementChild.previousElementSibling.querySelector('mark'));
        await frame();
        const scroll = [];
        for (let i = 1; i <= 9; ++i) {
            scroll.push(measure(() => {
                el('left').scrollTop = i * 480;
                el('left').dispatchEvent(new Event('scroll'));
            }));
        }
        check(el('right').scrollTop === el('left').scrollTop);
        const button = el('mergeButtons').children[180];
        check(!button.hidden && parseFloat(button.style.top) < 25);
        button.click();
        await ready(() => el('mergeButtons').childElementCount === 1998);
        check(el('left').value.split('\n')[180] === rows[180] + '0');
        const long = 'long text '.repeat(40);
        enter('left', 'a\n' + long + '\nb');
        enter('right', 'a\n' + long + '\nc');
        await ready(() => el('mergeButtons').childElementCount === 2);
        el('wrap').click();
        el('next').click();
        const last = el('leftLines').lastElementChild;
        check(last.classList.contains('current') && last.offsetTop > 56);
        check(Math.abs(parseFloat(el('mergeButtons').lastElementChild.style.top) -
                       (last.offsetTop - el('left').scrollTop + 1)) < 2);
        return {compare: compared, scroll: scroll.sort((a, b) => a - b)[4]};
    }
    case 'official.sql': {
        enter('input', 'SELECT COUNT(*) FROM orders');
        const firstFormat = measure(() => el('format').click());
        check(el('result').textContent.includes('COUNT(*)'));
        const paste = measure(() => enter('input', 'SELECT price FROM orders WHERE id = 123;\n'.repeat(700)));
        const format = measure(() => el('format').click());
        check(el('result').textContent.split(';').length === 701);
        return {firstFormat, paste, format};
    }
    case 'official.json': {
        enter('input', JSON.stringify(Array.from({length: 3000}, (_, id) => ({id, a: '文本', b: true}))));
        const start = now();
        const firstBatch = measure(() => el('format').click());
        await ready(() => el('result').firstElementChild?.lastElementChild?.textContent === ']');
        const complete = now() - start;
        await frame();
        await frame();
        const collapse = measure(() => el('collapse').click());
        check(!el('result').querySelector('details[open]'));
        await frame();
        const expand = measure(() => el('expand').click());
        check(el('result').querySelectorAll('details[open]').length === 3001);
        await frame();
        const result = el('result');
        result.scrollTop = result.scrollHeight;
        await frame();
        await frame();
        check(result.firstElementChild.lastElementChild.getBoundingClientRect().bottom <= result.getBoundingClientRect().bottom + 1);
        const clear = measure(() => el('clear').click());
        check(!el('result').textContent);
        return {firstBatch, complete, collapse, expand, clear};
    }
    case 'official.timestamp': {
        document.querySelector('[data-mode=batch]').click();
        const raw = Array.from({length: 10000}, (_, i) => 1700000000 + i).join('\n');
        const start = now(), out = el('out'), input = el('batchInput');
        enter('batchInput', raw);
        await ready(() => out.querySelector('.outLine'));
        const first = now() - start;
        await ready(() => !el('copyBatch').disabled);
        const complete = now() - start;
        const rows = out.querySelectorAll('.outLine');
        check(rows.length === 10000 && rows[9999].querySelector('button').title.includes('10000'));
        input.scrollTop = input.scrollHeight;
        await ready(() => out.scrollTop > 0 && out.scrollTop === input.scrollTop);
        await frame();
        check(rows[9999].getBoundingClientRect().bottom <= out.getBoundingClientRect().bottom);
        check(rows[9999].getBoundingClientRect().top >= out.getBoundingClientRect().top);
        const lastCopy = rows[9999].querySelector('button');
        await ready(() => lastCopy.querySelector('svg'));
        const sdk = window.toolbox;
        let copied;
        try {
            window.toolbox = {...sdk, clipboard: {writeText: async text => { copied = text; }}};
            check(window.toolbox !== sdk);
            lastCopy.click();
            check(copied === rows[9999].childNodes[1].textContent);
        } finally { window.toolbox = sdk; }
        const edit = measure(() => enter('batchInput', '1700000000'));
        check(out.querySelectorAll('.outLine').length === 1);
        enter('batchInput', raw);
        enter('batchInput', 'bad\n1700000000');
        await frame();
        check(out.querySelectorAll('.outLine').length === 2 && out.querySelector('.error'));
        el('locate').click();
        check(input.value.slice(input.selectionStart, input.selectionEnd) === 'bad');
        return {first, complete, edit};
    }
    case 'official.wechat-editor': {
        const md = '## 标题\n\n这是段落，包含 **加粗** 文字和一段行内代码 `hello`。\n\n'.repeat(200);
        const start = now();
        enter('input', md);
        await ready(() => el('preview').textContent.includes('hello') && el('count').textContent.includes(String(md.length)));
        return {preview: now() - start};
    }
    case 'official.image-workbench': {
        const canvas = document.createElement('canvas');
        canvas.width = 3840; canvas.height = 2160;
        canvas.getContext('2d').fillRect(0, 0, canvas.width, canvas.height);
        const blob = await new Promise(resolve => canvas.toBlob(resolve));
        const file = new File([blob], 'sample.png', {type: 'image/png'});
        const start = now();
        const item = await loadFile(file);
        const decode = now() - start;
        const [result] = await runImageWorker('resize', [item], {...defaults(), width: 960, height: 540});
        URL.revokeObjectURL(item.url);
        check(result.width === 960 && result.height === 540 && result.blob.size);
        return {decode, resize: now() - start - decode};
    }
    case 'official.calendar': {
        const month = el('month').value;
        const next = measure(() => el('next').click());
        check(el('month').value !== month);
        const back = measure(() => el('previous').click());
        check(el('month').value === month);
        return {next, back};
    }
    case 'official.translator': {
        const edit = measure(() => enter('input', 'Hello world '.repeat(200)));
        check(!el('translate').disabled);
        return {edit};
    }
    default: throw Error('Missing Web workload');
    }
})(__APP_ID__).then(result => {window.benchmarkResult = result;},
                    error => {window.benchmarkResult = {error: String(error), stack: error.stack};});
null;

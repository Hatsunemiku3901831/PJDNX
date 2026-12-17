// Exercise the generated page's actual inline filter against its rendered rows, offline.
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const page = fs.readFileSync('private/windows-report/index.html', 'utf8');
const data = JSON.parse(fs.readFileSync('private/windows-report/records.json','utf8'));
const rows = Array.from(page.matchAll(/<tr data-pack="([^"]*)" data-state="(\d+)" data-alias="([^"]*)">([\s\S]*?)<\/tr>/g),
    ([,pack,state,alias,cells])=>({dataset:{pack,state,alias},textContent:cells.replace(/<[^>]+>/g," ")}));
assert.equal(rows.length, data.records.length);
assert(!/@[A-Z]+@/.test(page));
const ids = Object.fromEntries(['q','group','filter','count','empty','clear'].map(id=>[id,{
    value:'',focus(){},addEventListener(evt,fn){this[evt]=fn;}}]));
const document = { getElementById:id=>ids[id], querySelectorAll:()=>rows };
vm.runInNewContext(page.split('<script>')[1].split('</script>')[0],{document},{timeout:2000});
function check(count){
    assert.equal(ids.count.textContent,count+' 条');
    assert.equal(ids.empty.hidden, count!==0);
    assert.equal(rows.filter(r=>!r.hidden).length,count);
}
check(data.records.length);
ids.filter.value='1'; ids.filter.input();
check(data.records.filter(x=>x.slot&&!x.extra.length).length);
ids.group.value='EdenClubMixPack'; ids.group.input();
check(data.records.filter(x=>x.slot && !x.extra.length && x.pack===ids.group.value).length);
ids.q.value='１３６９ ９００'; ids.q.input(); check(1);
ids.q.value='not-a-record-12345'; ids.q.input(); check(0);
ids.clear.click(); check(rows.length);
ids.filter.value='2'; ids.filter.input(); check(7);
ids.q.value='catch the wave'; ids.q.input(); check(1);
ids.clear.click(); ids.filter.value='3'; ids.filter.input();
check(data.records.filter(x=>x.extra.length).length);
ids.clear.click(); ids.filter.value='hold'; ids.filter.input();
check(data.records.filter(x=>x.hold).length);
ids.clear.click(); ids.filter.value='active'; ids.filter.input();
check(data.records.filter(x=>x.slot).length);
ids.clear.click(); ids.filter.value='0'; ids.filter.input();
check(data.records.filter(x=>!x.slot&&!x.coreVoice).length);
console.log('Offline report filters OK:',rows.length,'rows');

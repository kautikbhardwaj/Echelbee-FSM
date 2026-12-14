"use strict";
const fs=require('node:fs'),{parseCounterText}=require('../milesweb-backend/workflow-domain');
const actual=JSON.parse(fs.readFileSync(process.argv[2],'utf8').replace(/^\uFEFF/,'')),expected=JSON.parse(fs.readFileSync(process.argv[3],'utf8'));
let failures=0;const results=[];
for(const item of actual){const parsed=parseCounterText(item.text,{lines:item.lines}),target=expected[item.fixture],checks=[];for(const[field,value]of Object.entries(target||{})){if(field==='counters')for(const[k,v]of Object.entries(value))checks.push({field:k,passed:parsed.counters[k]===v});else checks.push({field,passed:String(parsed[field]).toUpperCase()===String(value).toUpperCase()});}failures+=checks.filter(c=>!c.passed).length;results.push({fixture:item.fixture,checks,parsed});console.log(JSON.stringify({fixture:item.fixture,passed:checks.filter(c=>c.passed).length,total:checks.length,failedFields:checks.filter(c=>!c.passed).map(c=>c.field)}));}
if(process.argv[4])fs.writeFileSync(process.argv[4],JSON.stringify(results,null,2),{mode:0o600});if(failures)process.exitCode=1;

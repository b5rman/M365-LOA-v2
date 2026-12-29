'use strict';
const {test,after}=require('node:test');
const assert=require('node:assert/strict');
const {runReport,runRemediationDoc,validRemediationPayload,cleanupTempDirs}=require('./helpers/cli.js');
const {docxText}=require('./helpers/docx.js');
after(cleanupTempDirs);
for(const style of ['Classic','Current']){
  for(const scope of ['Assessment','Actions']){
    test(style+' Word shows only '+scope+' review counts',()=>{
      const view={Label:'Assessment',WordStyle:style,TrialNotice:'Trial values remain conditional.',
        AssessmentReview:'The consultant confirmed 3 facts across the assessment.',
        ActionsReview:'The consultant confirmed 1 fact for accounts in the action plan.'};
      const r=scope==='Assessment'?runReport({reportView:view}):runRemediationDoc({...validRemediationPayload(),reportView:view});
      assert.equal(r.status,0,r.stderr);
      const text=docxText(r.outputPath);
      assert.equal(text.split(view[scope+'Review']).length,2);
      assert.ok(!text.includes(view[scope==='Assessment'?'ActionsReview':'AssessmentReview']));
      assert.ok(text.includes(view.TrialNotice));
    });
  }
}

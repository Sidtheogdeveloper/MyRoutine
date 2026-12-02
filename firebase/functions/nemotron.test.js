const { test } = require('node:test');
const assert = require('node:assert/strict');
const { generate } = require('./nemotron');

test('weekly metrics accept aggregates and reject hidden sensitive fields', () => {
  const metric = {sessions: 2, sets: 12, volumeKg: 400, cardioMeters: 1500, cardioSeconds: 600};
  assert.equal(generate.prepare({operation:'weekly', data:{current:metric, previous:metric}}).length, 2);
  assert.throws(() => generate.prepare({operation:'weekly', data:{current:{...metric, route:[1,2]}, previous:metric}}));
  assert.throws(() => generate.prepare({operation:'set', data:{text:'eight reps', choices:[{id:1,name:'Bench press', notes:'private'}],unit:'kg'}}));
});

test('structured generation rejects incomplete or unsafe output', () => {
  assert.throws(() => generate.parse('{"items":[{"exerciseId":7,"sets":40,"reps":8}]}','routine'));
  assert.throws(() => generate.parse('{"exerciseId":7,"reps":8,"load":30}','set'));
  assert.throws(() => generate.parse('[]','history'));
  assert.deepEqual(generate.parse('{"clarify":"Which press?"}','set'), {clarify:'Which press?'});
});

test('mocked NVIDIA request targets the exact model and validates the response', async () => {
  const fetchBefore = global.fetch;
  global.fetch = async (url, config) => {
    assert.equal(url,'https://integrate.api.nvidia.com/v1/chat/completions');
    assert.equal(JSON.parse(config.body).model,'nvidia/nemotron-3-ultra-550b-a55b');
    return new Response(JSON.stringify({choices:[{message:{content:'{"finding":"Two workouts","suggestion":"Plan a third"}'}}]}));
  };
  try {
    const result = await generate([], 'synthetic-test-key', 'weekly');
    assert.equal(result.finding, 'Two workouts');
  } finally { global.fetch = fetchBefore; }
});

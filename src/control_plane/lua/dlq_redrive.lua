-- Caller supplies a page position plus member revision, never a Redis key or payload.
local marker='joobqui:operation:v1:'..ARGV[1]
local prior=redis.call('GET',marker)
if prior then
  if prior~=ARGV[2] then return -2 end
  return 1
end
local members=redis.call('ZREVRANGE','joobq:dead_letter',ARGV[3],ARGV[3])
local member=members[1]
if not member or #member>16384 or redis.sha1hex(member)~=ARGV[4] then return 0 end
local job=cjson.decode(member)
if job.jid~=ARGV[5] or type(job.queue)~='string' or #job.queue>100 or not string.match(job.queue,'^[%w_.:%-]+$') then return 0 end
local kind=redis.call('TYPE',job.queue).ok
if kind~='list' and kind~='none' then return -3 end
local countkind=redis.call('TYPE','joobq:dead_letter:counts').ok
if countkind~='hash' and countkind~='none' then return -3 end
local retries=job.max_retries
if type(retries)~='number' or retries<0 or retries>1000 or retries~=math.floor(retries) then return -3 end
job.status='enqueued'; job.retries=retries; job.expires=tonumber(ARGV[6])+86400000; job.error=cjson.null
local payload=cjson.encode(job)
-- Reserve the recovery marker before allocating queue storage. A failed push
-- removes it. All operations after a successful push are non-allocating removal
-- or best-effort derived count maintenance; the recovery marker remains.
redis.call('SET',marker,ARGV[2],'EX',172800)
local pushed=redis.pcall('RPUSH',job.queue,payload)
if type(pushed)=='table' and pushed.err then redis.call('DEL',marker); return -3 end
redis.call('ZREM','joobq:dead_letter',member)
redis.call('DEL','joobq:retry_lock:'..job.jid)
redis.pcall('HINCRBY','joobq:dead_letter:counts',job.queue,-1)
return 1

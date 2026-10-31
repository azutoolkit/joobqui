-- Fixed SDK keys, no keyspace scans, worker execution or reader-side writes.
local resource, offset, queue, state, id = ARGV[1], tonumber(ARGV[2]), ARGV[3], ARGV[4], ARGV[5]
local items, bytes, skipped = {}, 0, 0
local function add(v)
  local text=cjson.encode(v)
  if #text > 16384 or bytes + #text > 180000 then skipped=skipped+1; return end
  bytes=bytes+#text; items[#items+1]=text
end
local function decode(text)
  if not text or #text > 16384 then skipped=skipped+1; return nil end
  local ok,v=pcall(cjson.decode,text)
  if ok and type(v)=='table' then return v end
  skipped=skipped+1; return nil
end
local function safe(v)
  return type(v)=='string' and #v<=100 and string.match(v,'^[%w_.:%-]+$')
end
local total, consumed, catalog_status = 0, 0, 'unpublished'
local next_cursor=cjson.null
local catalog
local raw=redis.call('GET','joobqui:catalog:v1')
if raw then
  if #raw>65536 then return redis.error_reply('catalog too large') end
  local ok,v=pcall(cjson.decode,raw)
  if ok and v.version==1 then catalog=v; catalog_status='published' else return redis.error_reply('invalid catalog') end
end
local names, known={},{}
local function name(n)
  if safe(n) and not known[n] and #names<100 then names[#names+1]=n; known[n]=true end
end
if resource=='queues' or resource=='jobs' then
  for _,n in ipairs(redis.call('ZRANGE','joobqui:queues:v1',0,99)) do name(n) end
  if catalog and type(catalog.queues)=='table' then
    for i=1,math.min(#catalog.queues,100) do name(catalog.queues[i]) end
  end
  for _,worker in ipairs(redis.call('ZREVRANGE','joobq:workers',0,49)) do
    if #worker<=200 then
      local w=decode(redis.call('GET','joobq:worker:'..worker))
      if w and type(w.queues)=='table' then for i=1,math.min(#w.queues,100) do name(w.queues[i]) end end
    end
  end
  table.sort(names)
  if queue=='' then queue=names[1] or '' end
end
if resource=='queues' then
  total=#names
  for i=offset+1,math.min(offset+25,total) do
    local q=names[i]
    add({id=q,name=q,waiting=redis.call('LLEN',q),processing=redis.call('LLEN','joobq:processing:'..q),processed=redis.call('HGET','joobq:stats:processed',q) or '0',status=redis.call('EXISTS','joobq:queue:'..q..':paused')==1 and 'paused' or 'active'})
    consumed=consumed+1
  end
elseif resource=='jobs' or resource=='dlq' then
  local key, rawitems
  if resource=='dlq' then key='joobq:dead_letter'; total=redis.call('ZCARD',key); rawitems=redis.call('ZREVRANGE',key,offset,offset+24)
  elseif state=='delayed' then key='joobq:delayed_jobs'; total=redis.call('ZCARD',key); rawitems=redis.call('ZRANGE',key,offset,offset+24)
  elseif queue~='' then
    key=state=='processing' and 'joobq:processing:'..queue or queue
    total=redis.call('LLEN',key)
    if state=='processing' then rawitems=redis.call('LRANGE',key,offset,offset+24)
    else rawitems=redis.call('LRANGE',key,-offset-25,-offset-1) end
  else rawitems={} end
  if resource=='jobs' and state=='waiting' then
    local reversed={}; for i=#rawitems,1,-1 do reversed[#reversed+1]=rawitems[i] end; rawitems=reversed
  end
  for _,text in ipairs(rawitems) do
    consumed=consumed+1
    local job=decode(text)
    if job then add({id=job.jid or '',queue=job.queue or '',status=resource=='dlq' and 'dead' or state,payload=job,retries=job.retries or 0,position=offset+consumed-1,revision=redis.sha1hex(text)}) end
  end
elseif resource=='workers' then
  total=redis.call('ZCARD','joobq:workers')
  for _,worker in ipairs(redis.call('ZREVRANGE','joobq:workers',offset,offset+24)) do
    consumed=consumed+1
    if #worker<=200 then
      local w=decode(redis.call('GET','joobq:worker:'..worker)); if w then add(w) end
    else skipped=skipped+1 end
  end
elseif resource=='schedules' then
  local schedules=catalog and catalog.schedules or {}
  if type(schedules)~='table' then return redis.error_reply('invalid schedules') end
  total=math.min(#schedules,100)
  for i=offset+1,math.min(offset+25,total) do
    local s=schedules[i]; consumed=consumed+1
    if type(s)=='table' and safe(s.id) then
      local copy={id=s.id,name=s.name,expression=s.expression,timezone=s.timezone,queue=s.queue,job_type=s.job_type,status=redis.call('HEXISTS','joobqui:schedules:paused',s.id)==1 and 'paused' or 'active'}
      local last=redis.call('HGET','joobqui:schedules:last_run',s.id)
      if last then copy.last_run=decode(last) end
      add(copy)
    else skipped=skipped+1 end
  end
elseif resource=='workflow-builds' then
  -- SSCAN is bounded by Redis' compact-set maximum (512 entries), not keyspace size.
  local cursor=id~='' and id or '0'
  if not string.match(cursor,'^%d+$') or #cursor>20 then return redis.error_reply('invalid cursor') end
  local page=redis.call('SSCAN','joobq_pro:wf:builds:known',cursor,'COUNT',25)
  if #page[2]>512 then return redis.error_reply('build page too large') end
  total=redis.call('SCARD','joobq_pro:wf:builds:known')
  local clock=redis.call('TIME'); local now=tonumber(clock[1])*1000+math.floor(tonumber(clock[2])/1000)
  for _,set in ipairs(page[2]) do
    consumed=consumed+1
    if safe(set) then
      local data=decode(redis.call('HGET','joobq_pro:wf:builds:sets',set))
      local workers=redis.call('ZCOUNT','joobq_pro:wf:builds:workers:'..set,now-10000,'+inf')
      local backlog=redis.call('LLEN','wf_activities~'..set)
      add({id=set,builds=data and data.builds or {},workers=workers,backlog=backlog,pinned=redis.call('SCARD','joobq_pro:wf:builds:pinned:'..set),status=workers==0 and backlog>0 and 'stalled' or 'registered'})
    else skipped=skipped+1 end
  end
  if page[1]~='0' then next_cursor=page[1] end
elseif resource=='workflow-schedules' then
  total=redis.call('ZCARD','joobq_pro:wf:sched:all')
  for _,schedule in ipairs(redis.call('ZRANGE','joobq_pro:wf:sched:all',offset,offset+24)) do
    consumed=consumed+1
    if safe(schedule) then
      local s=decode(redis.call('HGET','joobq_pro:wf:sched:cfg',schedule))
      if s then add({id=schedule,name=s.workflow,expression=s.cron or tostring(s.interval_ms)..' ms',timezone=s.timezone,status=s.paused and 'paused' or 'active',overlap=s.overlap,next_run=redis.call('HGET','joobq_pro:wf:sched:st:'..schedule,'next'),last_workflow_id=redis.call('HGET','joobq_pro:wf:sched:st:'..schedule,'last_workflow_id')}) end
    else skipped=skipped+1 end
  end
elseif resource=='workflow-archive' then
  catalog_status=redis.call('GET','joobqui:archive:published:v1') and 'published' or 'unpublished'
  total=redis.call('ZCARD','joobqui:archive:v1')
  for _,run in ipairs(redis.call('ZREVRANGE','joobqui:archive:v1',offset,offset+24)) do
    consumed=consumed+1
    if safe(run) then
      local entry=decode(redis.call('GET','joobqui:archive:v1:'..run))
      if entry then add(entry) end
    else skipped=skipped+1 end
  end
elseif resource=='workflow-graph' then
  -- Single run projection; never read a raw definition, payload or fold history.
  local key='joobqui:workflow:run:v1:'..id
  local meta='joobq_pro:wf:meta:'..id
  local status=redis.call('HGET',meta,'status')
  if status then
    local row={id=id,status=status,publication_status='unpublished'}
    local size=redis.call('STRLEN',key)
    if size>131072 then return redis.error_reply('graph too large') end
    local rawgraph=redis.call('GET',key)
    if rawgraph then
      local ok,g=pcall(cjson.decode,rawgraph)
      if not ok or type(g)~='table' or g.version~=1 or g.id~=id or type(g.nodes)~='table' or #g.nodes<1 or #g.nodes>200 then return redis.error_reply('invalid graph') end
      if g.definition_hash~=redis.call('HGET',meta,'def_hash') or g.name~=redis.call('HGET',meta,'name') then return redis.error_reply('definition mismatch') end
      -- Whitelist fields even if a worker writes its own malformed projection.
      local nodes, ids, edges={}, {}, 0
      for _,n in ipairs(g.nodes) do
        if not safe(n.id) or ids[n.id] or type(n.dependsOn)~='table' or #n.dependsOn>20 or type(n.kind)~='string' or #n.kind>200 or type(n.status)~='string' or #n.status>200 or type(n.duration)~='string' or #n.duration>200 or type(n.x)~='number' or type(n.y)~='number' or math.abs(n.x)>100000 or math.abs(n.y)>100000 then return redis.error_reply('invalid node') end
        local fields=0; for k,_ in pairs(n.dependsOn) do if type(k)~='number' or k<1 or k>#n.dependsOn or k%1~=0 then return redis.error_reply('invalid dependencies') end; fields=fields+1 end
        if fields~=#n.dependsOn then return redis.error_reply('invalid dependencies') end
        ids[n.id]=true; edges=edges+#n.dependsOn
        nodes[#nodes+1]={id=n.id,label=n.id,kind=n.kind,status=n.status,duration=n.duration,x=n.x,y=n.y,dependsOn=n.dependsOn}
      end
      if edges>1000 then return redis.error_reply('too many edges') end
      for _,n in ipairs(nodes) do
        local seen={}
        for _,dep in ipairs(n.dependsOn) do if not ids[dep] or dep==n.id or seen[dep] then return redis.error_reply('invalid dependency') end; seen[dep]=true end
      end
      if type(g.observed_at)~='string' or #g.observed_at>40 or type(g.seq)~='string' or not string.match(g.seq,'^%d+$') or #g.seq>20 then return redis.error_reply('invalid observation') end
      local done, count={},0
      for pass=1,#nodes do
        local progressed=false
        for _,n in ipairs(nodes) do
          if not done[n.id] then
            local ready=true; for _,dep in ipairs(n.dependsOn) do if not done[dep] then ready=false end end
            if ready then done[n.id]=true; count=count+1; progressed=true end
          end
        end
        if count==#nodes then break end
        if not progressed then return redis.error_reply('cyclic graph') end
      end
      if type(g.name)~='string' or #g.name>200 then return redis.error_reply('invalid name') end
      row={id=id,name=g.name,status=status,definition_hash=g.definition_hash,seq=g.seq,observed_at=g.observed_at,nodes=nodes,description='Worker-published dependency observation',publication_status=g.seq==redis.call('HGET',meta,'seq') and 'current' or 'stale'}
    end
    -- Graphs have a separate bounded response budget from ordinary rows.
    -- Redis cjson encodes an empty table as {}; preserve the public array type.
    items[1]=string.gsub(cjson.encode(row),'"dependsOn":{}','"dependsOn":[]'); total=1; consumed=1
  end
elseif resource=='workflows' then
  total=redis.call('ZCARD','joobq_pro:wf:idx:all')
  local ids=id~='' and {id} or redis.call('ZREVRANGE','joobq_pro:wf:idx:all',offset,offset+24)
  for _,run in ipairs(ids) do
    consumed=consumed+1
    if #run<=200 then
      local key='joobq_pro:wf:meta:'..run
      local status=redis.call('HGET',key,'status')
      if status then
        local row={id=run,status=status,name=redis.call('HGET',key,'name'),seq=redis.call('HGET',key,'seq')}
        if id~='' then
          -- History is paged; never replay it or save a snapshot in the console.
          local history={}
          for _,event in ipairs(redis.call('LRANGE','joobq_pro:wf:hist:'..run,offset,offset+24)) do
            local v=decode(event); if v then history[#history+1]=v end
          end
          row.history=history; row.history_total=redis.call('LLEN','joobq_pro:wf:hist:'..run)
        end
        add(row)
      end
    else skipped=skipped+1 end
  end
end
local next_offset=cjson.null
if offset+consumed<total and consumed>0 then next_offset=offset+consumed end
if resource=='workflow-builds' then next_offset=next_cursor~=cjson.null and offset+consumed or cjson.null end
return '{"items":['..table.concat(items,',')..'],"total":'..total..',"next_offset":'..cjson.encode(next_offset)..',"next_cursor":'..cjson.encode(next_cursor)..',"skipped":'..skipped..',"queue":'..cjson.encode(queue)..',"queues":'..cjson.encode(names)..',"catalog_status":'..cjson.encode(catalog_status)..',"schedule_controls":'..cjson.encode(catalog and catalog.schedule_controls==true or false)..'}'

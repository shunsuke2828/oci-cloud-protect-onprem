whenever oserror exit failure
whenever sqlerror exit failure
set linesize 180 pagesize 80 feedback on
column db_unique_name format a30
column version_full format a24
column name format a24
column value format a54
column status format a22
column wallet_type format a22

prompt === DB version, RU and operating mode ===
select version_full from v$instance;
select db_unique_name, database_role, open_mode, log_mode, cdb from v$database;

prompt === Cloud Protect parameters ===
select name, value from v$parameter
where name in ('compatible', 'backup_tape_io_slaves')
order by name;

prompt === CDB/PDB and TDE wallet state ===
select con_id, name, open_mode from v$pdbs order by con_id;
select con_id, wallet_type, status from v$encryption_wallet order by con_id, wallet_type;

prompt === Allocated datafile size and approximate used size in GiB ===
with allocated as (
  select sum(bytes) bytes from v$datafile
), free_space as (
  select case when cdb = 'YES' then (select nvl(sum(bytes),0) from cdb_free_space)
         else (select nvl(sum(bytes),0) from dba_free_space)
         end bytes
  from v$database
)
select round(allocated.bytes / power(1024,3),2) allocated_gib,
       round((allocated.bytes - free_space.bytes) / power(1024,3),2) estimated_used_gib
from allocated cross join free_space;

prompt === Archived redo per day over the last seven days in GiB ===
select trunc(first_time) redo_day, round(sum(bytes)/power(1024,3),2) archived_gib
from (
  select min(first_time) first_time, max(blocks*block_size) bytes
  from v$archived_log
  where first_time >= trunc(sysdate)-6 and archived = 'YES' and blocks > 0
  group by thread#, sequence#, resetlogs_change#
)
group by trunc(first_time)
order by redo_day;

prompt === Recent RMAN jobs ===
column status format a24
column input_type format a22
select * from (
  select start_time, end_time, input_type, status, output_device_type
  from v$rman_backup_job_details
  order by start_time desc
) where rownum <= 10;

exit success

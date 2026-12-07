SELECT count(*), sum(hash(city)), sum(hash(user_agent)),
       sum(octet_length(session_id)), min(created_at), max(created_at)
FROM read_parquet('ours.parquet');

ALTER USER 'account_lookup'@'%' IDENTIFIED WITH mysql_native_password BY '602601b1097c8a521d1bc60f3ee93b99fced7f15';
CREATE USER 'exporter'@'%' IDENTIFIED BY '602601b1097c8a521d1bc60f3ee93b99fced7f15';
GRANT PROCESS, REPLICATION CLIENT ON *.* TO 'exporter'@'%';
GRANT SELECT ON performance_schema.* TO 'exporter'@'%';
FLUSH PRIVILEGES;
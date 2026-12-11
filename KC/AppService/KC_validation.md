##### pg db validation for deployment

```
SELECT r.name AS realm, u.username, u.email, u.enabled
FROM user_entity u JOIN realm r ON r.id = u.realm_id
ORDER BY r.name, u.username;
```

1. conn to pg host
```

psql "host=pghost.postgres.database.azure.com port=5432 dbname=postgres user=pgadmin sslmode=require"
Password for user pgadmin:
```
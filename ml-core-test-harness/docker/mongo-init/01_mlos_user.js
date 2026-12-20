db = db.getSiblingDB('mlos');
db.createUser({
  user: 'mlos_user',
  pwd: process.env.MONGO_APP_PASSWORD,
  roles: [{ role: 'readWrite', db: 'mlos' }]
});
# Beock

A strength-training log for iPhone and Apple Watch.

## Server

```sh
cd server
npm install
npm run db:migrate:local
npm run dev 
npm test
npm run deploy
```

## iOS

```sh
cd ios
python3 scripts/generate_project.py
open Beock.xcodeproj
```

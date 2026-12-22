import { db } from '../src/config/db';
import { verifyLedger } from '../src/services/ledger.service';

void verifyLedger(db)
  .then((report) => {
    console.log(JSON.stringify(report, null, 2));
    process.exitCode = report.ok ? 0 : 1;
  })
  .finally(() => void db.$disconnect());

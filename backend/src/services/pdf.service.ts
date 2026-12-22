import PDFDocument from 'pdfkit';
import { BANK_TIME_ZONE } from '../utils/time';
import { formatInr } from '../utils/money';
import type { accountService } from './account.service';
import type { presentTransaction } from './presenters';

const NAVY = '#0B1B3B';
const GREY = '#5B6478';
const DISCLAIMER = 'Simulated document from a portfolio project. NovaBank is not a real bank and no real money was moved.';

const formatDate = (d: Date, withTime = false) =>
  new Intl.DateTimeFormat('en-IN', { timeZone: BANK_TIME_ZONE, dateStyle: 'medium', ...(withTime ? { timeStyle: 'short' } : {}) }).format(d);

function render(title: string, draw: (doc: PDFKit.PDFDocument) => void): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({ size: 'A4', margin: 48, bufferPages: true, info: { Title: title, Author: 'NovaBank Demo' } });
    const chunks: Buffer[] = [];
    doc.on('data', (chunk: Buffer) => chunks.push(chunk));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);
    doc.rect(0, 0, doc.page.width, 84).fill(NAVY);
    doc.fill('#FFFFFF').font('Helvetica-Bold').fontSize(20).text('NovaBank', 48, 26).font('Helvetica').fontSize(11).text(title, 48, 52);
    doc.fill('#111827').y = 108;
    draw(doc);
    const { count } = doc.bufferedPageRange();
    for (let i = 0; i < count; i += 1) {
      doc.switchToPage(i);
      doc.page.margins.bottom = 0;
      doc.font('Helvetica').fontSize(8).fill(GREY).text(`${DISCLAIMER}  Page ${i + 1} of ${count}`, 48, doc.page.height - 36, { width: doc.page.width - 96, align: 'center' });
    }
    doc.end();
  });
}

export const receiptPdf = (t: ReturnType<typeof presentTransaction>) =>
  render('Transaction receipt', (doc) => {
    doc.font('Helvetica-Bold').fontSize(26).fill(NAVY).text(formatInr(t.amountMinor)).moveDown(0.8);
    const rows: [string, string | null][] = [
      ['Status', t.status], ['Reference', t.reference], ['Description', t.description], ['Direction', t.direction], ['Category', t.category],
      ['Counterparty', t.counterpartyName], ['Remarks', t.remarks], ['Created', formatDate(t.createdAt, true)], ['Completed', t.completedAt ? formatDate(t.completedAt, true) : null],
    ];
    for (const [name, value] of rows) {
      if (!value) continue;
      const { y } = doc;
      doc.font('Helvetica').fontSize(11).fill(GREY).text(name, 48, y, { width: 130 });
      const nameBottom = doc.y;
      doc.fill('#111827').text(value, 190, y, { width: 350 });
      doc.y = Math.max(doc.y, nameBottom) + 8;
    }
  });

export const statementPdf = (s: Awaited<ReturnType<typeof accountService.statement>>) =>
  render('Account statement', (doc) => {
    const lastDay = new Date(s.to.getTime() - 1);
    doc.font('Helvetica-Bold').fontSize(13).text(`${s.account.nickname} (${s.account.type.toLowerCase()})`);
    doc.font('Helvetica').fontSize(10).fill(GREY).text(`Account ${s.account.accountNumber}`).text(`${formatDate(s.from)} to ${formatDate(lastDay)}`).moveDown();
    doc.fill('#111827').text(`Opening balance: ${formatInr(s.openingMinor)}`).text(`Total credits: ${formatInr(s.totalCreditsMinor)}`)
      .text(`Total debits: ${formatInr(s.totalDebitsMinor)}`).text(`Closing balance: ${formatInr(s.closingMinor)}`).moveDown();

    const columns = [{ x: 48, w: 66 }, { x: 118, w: 112 }, { x: 234, w: 130 }, { x: 366, w: 86 }, { x: 456, w: 92 }];
    const row = (cells: string[], bold = false) => {
      doc.font(bold ? 'Helvetica-Bold' : 'Helvetica').fontSize(8.5);
      const height = Math.max(...cells.map((cell, i) => doc.heightOfString(cell, { width: columns[i]!.w })));
      if (doc.y + height > doc.page.height - 64) {
        doc.addPage();
        doc.y = 48;
      }
      const { y } = doc;
      cells.forEach((cell, i) => doc.text(cell, columns[i]!.x, y, { width: columns[i]!.w, align: i > 2 ? 'right' : 'left' }));
      doc.y = y + height + 6;
    };
    row(['Date', 'Reference', 'Description', 'Amount', 'Balance'], true);
    for (const line of s.lines) {
      row([formatDate(line.date), line.reference, line.description, `${line.direction === 'DEBIT' ? '-' : '+'}${formatInr(line.amountMinor)}`, formatInr(line.balanceMinor)]);
    }
    if (s.lines.length === 0) doc.text('No transactions in this period.', 48);
  });

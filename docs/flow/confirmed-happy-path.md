# User guide: from a request to a paid invoice

Everything here happens in your own Salesforce org. Set it up first with the [install guide](../GETTING_STARTED.md).

**What was tested.** The logic of these steps was run on a fresh install in July 2026, as an administrator, not by clicking. Signing by someone outside Salesforce was not tested. The screens and buttons below were read from the code of release 0.302.0.2.

---

## Which app to use

| Step | Who | App |
|---|---|---|
| 1. Ask | Anyone | Either |
| 2. Shape | Lead | Either |
| 3. Offer | Lead | **Delivery Hub Admin** |
| 4. Decide | Client | Either |
| 5. Build | Builder | Either |
| 6. Log hours | Builder | **Delivery Hub** |
| 7. Accept | Client | Either |
| 8. Invoice | Lead | **Delivery Hub Admin** |
| 9. Get paid | Lead | **Delivery Hub Admin** |

In both apps, the **Workspace** tab has tabs for Intake, Approvals and Close Outs. The Home page of the Delivery Hub app shows the same lists.

---

## 1. Ask

1. Open the **Report Issue** form. It is on the Home page, and in the bar at the bottom of the screen as **Ghost Recorder**.
2. Write a subject and the details. Choose a priority.
3. Send it.

The item appears in **Intake**. It is not on the board yet.

You can also press **New Work Item** on the board. That item goes straight to the board.

## 2. Shape

1. Open the item.
2. Set **Client Network Entity** to the client. **Do not skip this.** An item with no client is left off the invoice, and nothing warns you.
3. Write what "finished" means in **Acceptance Criteria**.
4. Fill in **Estimated Hours**.
5. In **Intake**, choose a developer and press **Route to dev**. The item moves to Ready for Sizing and appears on the board.

If the work is not needed, press **Dismiss** instead.

## 3. Offer

In the **Delivery Hub Admin** app:

1. Open the item and find the **Requests** list. Press **New**.
2. Set **Vendor** to your own company.
3. Fill in **Quoted Hours**.
4. Fill in **Cost Rate** only if this work has its own rate. The invoice then uses it instead of the client's default rate.
5. Save, and open the request.
6. Press **Send Offer to Vendor**. It sends the request for approval, whatever the name suggests. The status becomes Offer Sent. The message says the offer will be pushed to the vendor. You can ignore that.

## 4. Decide

The request appears under **Pending Work Approvals**. The approver chooses one:

| Button | What happens |
|---|---|
| **Approve** | The quoted hours are approved. The item moves to Ready for Development |
| **Approve w/ change** | Same, with a different number of hours |
| **Backlog** | Not now. The item goes back to the backlog |
| **Decline** | The request is closed with a reason, and the item is put on hold |

Delivery Hub saves who decided and when.

## 5. Build

Move the item along the board as the work goes on. Use the comments on the item to say what was done.

When the work is live, move the item to **Deployed to Prod**. The board only offers the next few stages. To skip ahead, change **Stage Name** on the item page.

## 6. Log hours

In the **Delivery Hub** app:

1. Open the item and find **Log Time**.
2. Enter the hours, the date and a note.
3. Press **Log Time**.

Hours are billable as soon as they are logged, even on work nobody has approved. To change that, see [optional features](../GETTING_STARTED.md#optional-features).

## 7. Accept

Items in Deployed to Prod appear under **Close Outs**. The client checks the work and presses **Mark Done**.

## 8. Invoice

In the **Delivery Hub Admin** app:

1. On the Home page, find **Documents** and press **Generate Document**.
2. Choose the **Invoice** template, the client, and the first and last day of the period.
3. Generate it, open it, and check your company's name, the hours and the total.
4. Press **Prepare Email** to send it with the PDF attached. If you send it yourself, press **Mark as Ready**, then **Mark as Sent**.

How the total is worked out:

- It counts hours dated inside the period, on items that belong to the client. Draft and rejected hours are left out.
- The rate comes from the request if it has one, then the work item, then the client.
- It does not check whether the work was approved or marked done.

An invoice is a snapshot. If you change the hours later, the invoice does not change. Generate it again for the same dates. The old one is marked Superseded.

## 9. Get paid

1. Open the sent invoice and press **Record Payment**.
2. Enter the amount and the date.

When the payments cover the total, the invoice becomes Paid. The next invoice for that client shows anything still owed from earlier periods.

---

## On main, not in 0.302.0.2

These changes are in the code but not in the released version:

- Report Issue fills in the client when the person's email matches one client.
- The item page in the Delivery Hub app has an **Approval** panel. It sends the hours to a named approver, and you can ask for more hours there.
- An offer cannot be sent when nobody is set to approve it.
- A declined item leaves the approval stage, so it no longer looks like it is waiting.
- **Close Outs** has "Not right, send it back".
- Intake can show draft items made from a note, and the item page can show proof of the finished work.

---

## If you bill through another company

Sometimes the invoice goes to another company at a different rate. Then keep a separate org just for invoices, and copy the approved hours there. Delivery Hub does not make this copy for you. Your client's org stays the source of truth.

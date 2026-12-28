# Install guide

This is the only install guide. It takes you from an empty org to a first invoice.

The steps were read from the code of release 0.302.0.2. They have not yet been clicked through in an empty org, so try them in a sandbox first.

---

## Before you install

- You need a system administrator login.
- Start with a sandbox.
- **You give people access yourself.** The install gives nobody a permission set.
- **It is quiet on day one.** Email, bell alerts, Slack and AI are all off. No background jobs run until you start them.

---

## 1. Install the latest release

1. Open the [latest release](https://github.com/Nimba-Solutions/Delivery-Hub/releases/latest) on GitHub.
2. Use the **Sandbox & Scratch Orgs** link for a sandbox, or the **Production & Developer Edition Orgs** link for production.
3. Log in as an administrator and follow the screens.
4. In Salesforce Setup, open **Permission Sets**. Assign **Delivery Hub Admin App** and **Delivery Hub App** to yourself, and **Delivery Hub App** to anyone else who will use it.
5. If Home shows **First steps** with a **Set up** button, press it. It makes the default settings and starts the background jobs. Release 0.302.0.2 and older don't have it. There, open the Developer Console, choose Debug, then Open Execute Anonymous Window, and run `delivery.DeliveryHubScheduler.scheduleAll();`.

## 2. Open Delivery Hub Admin and skip Quickstart Connection

Two main apps appear in the App Launcher:

| App | Who it is for |
|---|---|
| **Delivery Hub Admin** | The person who sets things up, adds clients and sends invoices |
| **Delivery Hub** | Everyone else. The Log Time card on a work item is only here |

Open **Delivery Hub Admin**.

**Skip Quickstart Connection.** It links your org to the publisher's and you don't need it. It is the "Delivery Hub Setup" card on both Home pages, and the last step of the "Getting Started" card in the Delivery Hub app. Pressing it:

- sends your org's name, its ID and a new key to the publisher;
- turns on two sync settings;
- adds the publisher as a vendor, so its name can end up on your invoices.

To hide both cards, open the **Delivery Hub Settings** tab, then **Home Visibility**, and hide "Getting Started Wizard" and "Delivery Hub Setup".

## 3. Add your own company

Do this before you add anyone else. Invoices and emails use the name of the oldest record of type Vendor or Both.

1. Open the **Network Entities** tab and press **New**.
2. Enter your company's name.
3. Set **Entity Type** to `Vendor` and **Status** to `Active`.
4. Fill in the address, contact email and phone. They go on your invoices.
5. Save.

If you skip this, invoices say "Your Organization".

## 4. Choose who approves work

1. In **Setup**, open **Custom Settings**.
2. Next to **Delivery Hub Settings**, press **Manage**, then edit the organization-level values.
3. In **Approver User ID**, paste the Salesforce ID of the user who approves work.
4. If you want a stand-in, fill in **Approver Backup User ID** too.
5. Save.

If the approver is a client, give them a Salesforce login and the `DeliveryHubApp` permission set. Clients see and approve work in your org. The package has no separate client website.

## 5. Add a client

1. On the Home tab of Delivery Hub Admin, find **Client Onboarding** and press **New Client**.
2. Enter the company name, contact email and hourly rate.
3. Press **Create Client & Generate Agreement**.

This creates the client and a draft agreement. You do not have to use the agreement. If you send it, note that the email has the PDF attached but no way to sign online. See [document signing](DOCUMENT_ACTIONING_FEATURE.md).

## 6. Try one item from start to finish

Follow the [user guide](flow/confirmed-happy-path.md) with one small item. In short:

1. Create a work item and **set its client**. An item with no client is left off the invoice, and nothing warns you.
2. Add a request with hours, and send it.
3. Approve it as the approver.
4. Log one hour. Set **Stage Name** on the item to Deployed to Prod. Then mark it done under Close Outs.
5. Generate the invoice.

Check that the invoice shows your company's name, one hour and the right total.

## 7. Install in production

Repeat the steps in production once you are happy.

---

## Permission sets

| Permission set | Who it is for |
|---|---|
| `DeliveryHubApp` | Everyone who works with items. Given to all active standard users by the installer |
| `DeliveryHubAdmin_App` | Administrators. Given to System Administrators by the installer |
| `DeliveryHubGuestUser` | The guest user of a public Salesforce Site. Only needed for public API access, or a signing page you build yourself |
| `Delivery_Hub_Gantt_Fullscreen` | Optional full-screen timeline |

To give one to someone else, go to **Setup > Permission Sets**, open it, and press **Manage Assignments**.

---

## Optional features

Everything here is off until you turn it on.

| Feature | How to turn it on |
|---|---|
| AI drafting | **Delivery Hub Settings** tab, **OpenAI**. Add your own OpenAI key. Work item text is then sent to OpenAI when you use an AI feature. Read [SECURITY.md](../SECURITY.md) first for how the key is stored |
| Hours need approval before billing | Set `RequireWorkLogApprovalDateTime__c`. New hours start as Draft and stay off invoices until approved. Approve them on the **Activity Feed** tab, under Hours |
| Block hours over the approved amount | Set `EnforceApprovalCapDateTime__c`. Without it, extra hours are saved and the request moves to Budget Hold |
| Show hours logged on unapproved work | Set `EnableUnapprovedHoursFlagDateTime__c`. A card appears on the Delivery Hub Home page |
| A copy of every document email | **Delivery Hub Settings** tab, **General**, "Document CC Email" |
| Slack comments | [Slack guide](SLACK_INTEGRATION.md) |
| Field history for your own objects | [Field tracking](FIELD_TRACKING.md) |
| API access for a website | [API guide](PUBLIC_API_GUIDE.md) |

The names ending in `DateTime__c` are fields on **Setup > Custom Settings > Delivery Hub Settings**. A date means on. Blank means off.

---

## Upgrade

1. Open the [latest release](https://github.com/Nimba-Solutions/Delivery-Hub/releases/latest).
2. Install it over the old version, in a sandbox first. You install each upgrade yourself.

The installer runs again. It does not change settings you have already saved. It gives the permission sets above to any active standard user who is missing them, so check this if you removed some on purpose.

---

## If something looks wrong

| What you see | Why | What to do |
|---|---|---|
| An invoice for zero, or missing items | The work item has no client, or the hours are outside the dates | Set the client on the item, check the dates, generate again |
| The wrong company on an invoice | An older Vendor or Both record exists | Correct that record, then generate again |
| You cannot approve a request | It has not been sent, or you are not the approver | Send the offer first. Check the approver setting |
| Close Outs is empty | It only lists items in the Deployed to Prod stage | Set **Stage Name** on the item to that stage |
| No Log Time card | You are in the admin app | Open the item in the Delivery Hub app |
| A document email could not be sent | Often, Salesforce has not verified your sending domain | Set up DKIM keys, or a verified Org-Wide Email Address in the settings |
| No scheduled jobs named "Delivery Hub Sync" | The installer could not schedule them | Run `delivery.DeliveryHubScheduler.scheduleAll();` in the Developer Console |

---

## Uninstall

Export anything you want to keep first. Uninstalling the package deletes its records. Then go to **Setup > Installed Packages** and press **Uninstall** next to Delivery Hub.

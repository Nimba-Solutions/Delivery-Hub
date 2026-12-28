<p align="center">
  <h1 align="center">Delivery Hub</h1>
  <p align="center">
    <strong>Work requests, approvals, hours and invoices, inside your own Salesforce org.</strong>
  </p>
  <p align="center">
    <a href="https://github.com/Nimba-Solutions/Delivery-Hub/actions/workflows/feature_test.yml"><img src="https://img.shields.io/github/actions/workflow/status/Nimba-Solutions/Delivery-Hub/feature_test.yml?label=CI&logo=github" alt="CI"></a>
    <a href="LICENSE.md"><img src="https://img.shields.io/badge/license-BSL_1.1-blue" alt="License"></a>
    <a href="https://github.com/Nimba-Solutions/Delivery-Hub/releases/latest"><img src="https://img.shields.io/github/v/release/Nimba-Solutions/Delivery-Hub?label=latest&logo=salesforce" alt="Latest Release"></a>
  </p>
  <p align="center">
    <a href="#install">Install</a> &middot; <a href="docs/flow/confirmed-happy-path.md">User guide</a> &middot; <a href="docs/ARCHITECTURE.md">Architecture</a> &middot; <a href="docs/PUBLIC_API_GUIDE.md">REST API</a> &middot; <a href="CONTRIBUTING.md">Contributing</a>
  </p>
</p>

---

## What is Delivery Hub?

Delivery Hub is a free app you install in your own Salesforce org. The work, the decisions, the hours and the invoices are all records there. That org is the one source of truth. There is no second copy to keep in step.

It takes a piece of work from a first request to a paid invoice:

1. **Ask.** Someone presses Report Issue and describes what they need.
2. **Shape.** The delivery lead sets the client and estimates the hours.
3. **Offer.** The lead sends the request, with its hours, for approval.
4. **Decide.** The client approves, approves with a change, moves it to the backlog, or declines.
5. **Build.** The work moves along the board.
6. **Log hours.** Time is logged on the work item.
7. **Accept.** The client checks finished work and marks it done.
8. **Invoice.** Delivery Hub multiplies hours by the rate and makes a draft invoice with a PDF.
9. **Get paid.** The payment is recorded against the invoice.

The [user guide](docs/flow/confirmed-happy-path.md) shows the screen and button for each step.

Delivery Hub is an unlocked package in the `delivery` namespace. It is free to install and the code is public under the [Business Source License 1.1](LICENSE.md). Each release becomes Apache 2.0 after four years.

### If you bill through another company

Sometimes the invoice goes to another company, at a different rate from the one your client sees. Then keep a separate Salesforce org just for invoices, and copy the approved hours there. Work is never managed there. The client's org stays the source of truth. Delivery Hub does not make this copy for you.

---

## Install

1. Open the [latest release](https://github.com/Nimba-Solutions/Delivery-Hub/releases/latest). It has one link for sandboxes and one for production.
2. Install it in a sandbox first.
3. Follow the [install guide](docs/GETTING_STARTED.md).

Two things to know before you start:

- **Skip Quickstart Connection.** It links your org to the publisher's and you don't need it. It sends your org's name, its ID and a new key to the publisher, and turns on two sync settings.
- **You give people access yourself.** The install gives nobody a permission set and starts no background jobs. The install guide shows how.

---

## What else is in the package

You do not need any of these to run the steps above.

- **Board and timeline.** A Kanban board and a Gantt timeline. The board's stages come from custom metadata. Seven workflow types ship: Software Delivery, Loan Approval, Change Management, Implementation Project, Onboarding Checklist, Operations and Support Triage.
- **Documents.** Templates for invoices, status reports, client agreements, contractor agreements and a security audit. People in your org can sign documents. Signing by people outside Salesforce needs a page you build yourself.
- **REST API.** For websites and other systems. See the [API guide](docs/PUBLIC_API_GUIDE.md).
- **CSV import** of existing work.
- **Off until you turn them on:** email and bell notifications, Slack comments, AI drafting with your own OpenAI key, scheduled invoices, overdue reminders and the daily digest.

Sync between two Salesforce orgs is no longer offered. The code is still in the package for existing connections.

---

## How well tested is it?

The logic of the steps above was tested on a fresh install in July 2026, as an administrator, not by clicking. Try it in a sandbox before you rely on it.

---

## Documentation

| Document | What it is for |
|---|---|
| [Install guide](docs/GETTING_STARTED.md) | Install, set up your first client, upgrade |
| [User guide](docs/flow/confirmed-happy-path.md) | From a request to a paid invoice, step by step |
| [Architecture](docs/ARCHITECTURE.md) | Objects, services and permissions |
| [REST API](docs/PUBLIC_API_GUIDE.md) | Endpoints for websites and other systems |
| [Contributing](CONTRIBUTING.md) | How to change the package |

The full list is in [docs/README.md](docs/README.md). What changed in each version is in [GitHub Releases](https://github.com/Nimba-Solutions/Delivery-Hub/releases).

---

## Development

You need [CumulusCI](https://cumulusci.readthedocs.io/), the Salesforce CLI, Git, and a Salesforce Dev Hub that can create scratch orgs.

```bash
git clone https://github.com/Nimba-Solutions/Delivery-Hub
cd Delivery-Hub
cci flow run dev_org --org dev
cci org browser dev
```

On Windows, read the [test org playbook](docs/DELIVERY-HUB-PLAYBOOK.md) first. Some of the usual commands report success there when they failed.

All changes go through a pull request. See [CONTRIBUTING.md](CONTRIBUTING.md).

---

## Help

- **Bugs and ideas:** [open an issue](https://github.com/Nimba-Solutions/Delivery-Hub/issues)
- **Security problems:** see [SECURITY.md](SECURITY.md). Do not open a public issue.

---

<p align="center">
  Built by <a href="https://cloudnimbusllc.com">Cloud Nimbus LLC</a>
</p>

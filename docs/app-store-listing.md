# App Store listing — Nudge 1.0
Draft for App Store Connect. Character counts are measured, not estimated;
Apple rejects anything over the limit at save time.

## App name
`22/30` ok — shown under the icon
```
Nudge — AI Agent Inbox
```

## Subtitle
`26/30` ok — shown under the name in search
```
Approve on the lock screen
```

## Keywords
`100/100` ok — never shown to users
```
human,loop,oncall,escalation,automation,workflow,decision,devops,mcp,llm,bot,alert,notify,team,async
```

## Promotional text
`151/170` ok — editable later without a review
```
Your agents work while you don't. When one hits a decision only a person can make, your phone buzzes — and you answer in one tap, from the lock screen.
```

## Description
`2049/4000` ok
```
An agent working on its own eventually reaches a decision that isn't its to make. Deploy on a Friday? Refund this customer? Drop the column?

Today it either guesses, or it stops and waits for somebody to notice a log.

Nudge gives it a third option: ask.

The question goes to whoever on your team can actually answer it. Their phone buzzes once. They answer in one tap from the lock screen. The agent carries on — and the decision is on the record, with the name of the person who made it.


HOW IT WORKS

• Your agent asks a question through Nudge
• Nudge picks the right person — by what they know, and whether they're awake where they are
• Their phone buzzes, even through Focus
• They answer from the lock screen, without unlocking or opening anything
• No answer in time? It moves to the next person automatically


WHAT YOU GET

• Real answers on the lock screen. The agent's actual options appear as buttons — not a generic alert that makes you open an app to find out what it wanted.

• Routing by expertise and working hours. Nobody gets woken at 3am for something a colleague who is already awake could answer.

• Automatic escalation. If the first person doesn't respond, the question moves on by itself rather than quietly expiring.

• A full record. Every question, who was asked, who answered, what they chose, and how long it took.

• Free text when the options don't fit. Reply in your own words straight from the notification.


BEFORE YOU DOWNLOAD

Nudge is one half of a pair. The app is where questions arrive; the questions come from an agent you connect to it.

Nudge runs as an MCP server, so any agent that speaks MCP can ask through it. Connecting takes a single command on your computer — the app shows you a pairing code and the exact line to run.

Until you connect an agent, the app will sit empty, because nothing is asking you anything yet.


WHO IT'S FOR

Developers and teams running AI agents that act on their own — in deployments, in support, in data work — who would rather be asked than find out afterwards.

```

## App Review notes
Not public. This one matters — see the warning below.
```
Nudge is the phone half of an agent tool. Questions arrive from an AI agent
connected over MCP, so to see the app do anything, an agent must be paired.

To test without setting anything up:

1. Open the app and enter any name. This creates a team.
2. Tap "Pair an agent". A six-character code appears.
3. On a Mac or PC with Node 20+, run:
       npx -y agent-nudge pair <CODE>
4. Then send a test question:
       npx -y agent-nudge test
   This sends a real two-option question and waits for the answer.
5. Lock the device. The notification arrives; press and hold it to see the
   options, and answer without unlocking. The command on the computer
   prints the answer it received.

If you would prefer we send questions to a test account from our side,
contact us and we will trigger them on request while you review.
```

## Where this went

Filled into App Store Connect on 27 December. Apple ID **6852748648**,
bundle `com.chitrakshmalik.nudge`, SKU `nudge-ios-1`.

Set from this file: name, subtitle, promotional text, description,
keywords and the App Review notes. Also set there, and not in this file:

| | |
|---|---|
| Support and marketing URL | `https://nudge-production-80eca261.up.railway.app/` |
| Privacy policy URL | `https://nudge-production-80eca261.up.railway.app/privacy.html` |
| Category | Developer Tools, with Productivity second |
| Copyright | 2026 Chitraksh Malik |
| Age rating | 4+, calculated; no override |
| Price | Free, all 175 countries |
| Release | automatically, once App Review approves |
| Privacy labels | name, device id, other user content, other data — all App Functionality, all linked, none for tracking |

Still empty, because they are not mine to fill: the App Review contact
name, phone and email, and the build itself.

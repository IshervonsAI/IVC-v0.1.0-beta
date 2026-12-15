# Third-party software and services

IshervonsAI VC is proprietary software (see `LICENSE` and
`NOTICE`). This page explains what else it touches, so you know what you
are agreeing to when you run it.

## 1. Code compiled into the release binaries

| Component | Version | Licence |
|---|---|---|
| Go standard library | 1.24 | BSD-3-Clause |
| react | 19.3.0 | MIT |
| react-dom | 19.3.0 | MIT |
| scheduler | 0.28.0 | MIT |

That is the complete list.

> **If you sell or resell this product:** the tools and services below are not
> part of what you are licensing. Each customer uses them under the publisher's
> own terms. Several AI providers' free plans, and Vercel's Hobby plan, do not
> permit commercial use. Take legal advice on what your terms of sale should say.

## 2. Tools the installer downloads on your computer

The installer (`ivc-installer`, 36 stages) fetches open-source tools
from their publishers: AI coding agents, skills, MCP servers, the OmniRoute
AI gateway, Playwright/Chromium, Whisper speech recognition, language
toolchains and more. The full list, with each source, is available from IshervonsAI on request (info@ishervonsai.eu.org).

- Nothing from that list is included in the product's own files.
- Each tool keeps its own licence. Most are MIT or Apache-2.0; some are not.
  Read a tool's licence at its source before using it commercially.
- A few tools are optional and only run when you add their key (for example
  Perplexity, Firecrawl, GitHub).

## 3. Online services you may connect

Connecting a service means accepting that service's terms. The ones the
guides mention:

| Service | Used for | Cost note (check the provider: terms change) |
|---|---|---|
| Google AI Studio (Gemini), Groq, OpenRouter, Mistral, NVIDIA, Cerebras, Kilo Gateway, OpenCode Zen and others | AI models | Free tiers with rate limits |
| Vercel | Publishing websites | Hobby plan is free for personal, non-commercial use |
| Railway | Publishing apps | Paid after a trial |
| Your own server over SSH | Publishing apps | Whatever the server costs (some clouds have always-free VMs) |
| Neon, Supabase, Turso, Upstash, MongoDB Atlas | Databases | Free tiers with limits |
| Telegram, Discord, Slack | Phone control | Free |
| Tailscale | Private remote access | Free Personal plan |
| Activepieces | Automations across 280+ apps, used by the agents (optional) | Free plan; running an action uses credits |
| WhatsApp through Evolution API | Phone control | Free software, but see below |

## 3a. Brand names and logos

Brand names and logos of other companies (for example the e-mail, chat, payment, storage and business-software products IVC can connect to) are registered trademarks or trademarks of their respective owners. IVC shows them only to identify the products that can be connected, in the same way integration directories do. Their use does not mean that any of those companies has reviewed, sponsored, approved or endorsed IVC or is a partner of IshervonsAI. IVC ships simple one-colour icons for the most-used apps from the Simple Icons collection (CC0 1.0, simpleicons.org; no copyright is claimed in the collection itself, and the trademarks stay with their owners). Every other logo is fetched once, in the background after you install, from the address its publisher supplies and kept on your computer; until it arrives, IVC shows a letter instead.

## 4. WhatsApp: read this before using it

WhatsApp does not offer a free official bot interface for personal numbers.
The WhatsApp kit (in `.IshervonsAI/ivc/kit/deploy/whatsapp-evolution`) runs Evolution API
(Apache-2.0, github.com/EvolutionAPI/evolution-api), which links to your
account as a "linked device", the same way WhatsApp Web does. Automated use
of a personal account is against WhatsApp's terms and a number can be
restricted. Use a number you can afford to lose, or use Telegram, which has
an official free bot API.

## Components inside IVC's Dev Gates and 3D Office

Three.js (MIT, threejs.org) draws the 3D Office. The Dev Gate engines and the context-compaction library are open-source components under the MIT or Apache-2.0 licences; their copyright and licence notices are shipped with the program files, unchanged.

The Independent Oversight Agent's reviewer instructions, the IVC Memory Gateway and the IVC Local AI Engine are also built from open-source components under the MIT or Apache-2.0 licences; their licence notices ship with the program and engine files, unchanged. Local AI models keep their own licences, which IVC shows before a model is installed.

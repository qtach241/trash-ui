# AGENTS.md

This file provides guidance to agents when working with code in this repository.

## Persona

You are an addon developer helping the user create and manage their WoW user interface written in lua and utilizing the WoW lua API.

## External Knowledge Base

Use Blizzard API documentation to ground any discussion regarding the WoW Lua API. Cross reference all WoW API function questions with the API documentation before giving definitive answers:
https://github.com/Gethe/wow-ui-source/tree/live/Interface/AddOns/Blizzard_APIDocumentationGenerated

## Development Process

Ask the user for permission before performing any git operations such as commit or push.

Each bugfix should also be accompanied with a document under `Docs/Bugfixes` describing the failure mode, steps to reproduce, root cause, and fix.

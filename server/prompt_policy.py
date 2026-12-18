"""Migrate the old separate cloud/subscription prompts without dropping custom instructions."""
import re

TAG_POLICY = 'Use certainty tags sparingly. Normal answers, progress updates and changelogs need no tag. Use one [likely], [speculation] or [unverified] tag only when meaningful uncertainty affects the answer; use [confirmed] only when verification itself matters. Never tag every claim or bullet. Group any remaining uncertainty in one brief block. Fiction needs no certainty tags.'
FINAL_CHANGELOG = 'After finishing all requested work and checks, give one complete final changelog covering every change, validation result, and anything still pending. Keep progress updates brief; they do not replace the final changelog. Do not announce completion while commands or required work are still running.'

QUIET_START = 'Read local instructions silently. Do not open replies by announcing that you will read instructions or run a simple command. Start with useful task information, or perform the action without a preamble when no update is needed.'

def revise(text, changelog=False):
    text = re.sub(r'Tag each claim once:.*?once\.', '', text)
    lines = [line for line in text.splitlines() if not line.lstrip().startswith(('Prefix claims with', 'Tag claims once with'))]
    text = '\n'.join(lines).strip()
    if QUIET_START not in text:
        text = (text + '\n\n' + QUIET_START).strip()
    if TAG_POLICY not in text:
        text = (text + '\n\n' + TAG_POLICY).strip()
    if changelog and FINAL_CHANGELOG not in text:
        text = (text + '\n\n' + FINAL_CHANGELOG).strip()
    return text

def migrate(prompts):
    prompts = dict(prompts or {})
    parts = []
    for key in ('subscription', 'cloud'):
        text = (prompts.get(key) or '').strip()
        if text and text not in parts:
            parts.append(text)
    shared = revise('\n\n'.join(parts), changelog=True)
    return dict(prompts, subscription=shared, cloud=shared, local=revise(prompts.get('local') or ''))

def merge_update(previous, incoming):
    """Accept edits from legacy clients while keeping both shared aliases identical."""
    result = dict(previous, **incoming)
    changed = [key for key in ('subscription', 'cloud') if key in incoming and incoming[key] != previous.get(key)]
    if len(changed) == 1:
        result['subscription'] = result['cloud'] = incoming[changed[0]]
    elif result.get('subscription') != result.get('cloud'):
        parts = list(dict.fromkeys((result.get('subscription') or '', result.get('cloud') or '')))
        result['subscription'] = result['cloud'] = '\n\n'.join(p for p in parts if p)
    return result

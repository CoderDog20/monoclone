# Publishing MonoClone safely

For the owner. Nothing here is run for you. Do each step yourself and check the result before the next one.

## 1. Decide the licence

`LICENSE.md` is a revocable personal licence. It forbids copying, modifying and redistributing, and it names the owner and the current repository. A public repository on GitHub still lets others view and fork it under GitHub's terms (section 11.3). If you want outside contributions or forks to be clearly allowed, pick a standard open source licence first and update `LICENSE.md`, `README.md` and `CONTRIBUTING.md`.

## 2. Swap in the public docs

1. Review `README.public.md` and `FILEINFO.public.md`.
2. Replace `README.md` and `FILEINFO.md` with them, in a commit of their own.
3. Review that private notes (`TODO.md`, `UI_HOLES.md`, `server/REVIEW_*.md`, `server/DEPLOY_NOTES.md`, `investigation.cany/`, `dist/`) are removed from the tree or kept out of the public copy.

## 3. Untrack list

Check what is tracked that should not be:

```
git ls-files | grep -E '\.(app|dmg|zip|key|pem|p12|mobileprovision)$|\.env|token|secret|password'
git ls-files dist investigation.cany refs ios/build
```

Remove anything personal or generated from tracking with `git rm --cached <path>` and add it to `.gitignore`. Keep source files needed to build.

## 4. Secret and personal-data scan

Search the working tree and the history. Replace the placeholders with your own names, hostnames, addresses and usernames.

```
git grep -nIE 'YOUR_NAME|YOUR_HOSTNAME|YOUR_USERNAME|[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|@gmail\.com'
git log -p --all | grep -nE 'sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|BEGIN (RSA|OPENSSH|EC) PRIVATE KEY'
```

If a secret ever appeared in history, rotate it, even after cleaning history.

## 5. Fresh history

The existing history contains the private setup. Publish from a fresh repository instead of making the old one public:

1. Make a clean copy of the final tree without `.git`.
2. In it run `git init`, add files, and make one first commit.
3. Create a new empty repository on GitHub (private at first).
4. Add it as `origin` and push the first commit.
5. Run the scan from step 4 once more on the new repository.
6. Keep the old private repository as your archive.

## 6. Tag and release notes

1. Confirm `VERSION` says `1.61`, then build and test: `swift build`, `swift test`.
2. Tag: `git tag -a v1.61 -m "MonoClone 1.61"`.
3. Push the tag when you are ready.
4. Write the release notes from the 1.61 section of `CHANGELOG.md`. Attach a signed `MonoClone-1.61.app` zip only if you want to, and say it is unsigned for other machines if it is.

## 7. Make it public

Only after the checks above, change the repository visibility in GitHub settings, enable private vulnerability reporting (needed by `SECURITY.md`), and check that the CI workflow runs. The `macos-26` runner label in `.github/workflows/ci.yml` may need adjusting.

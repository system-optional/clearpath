<!-- Excerpt of section 6 of the network policy contract, edited for publication. Read-only input of core/scripts/gen-netrule-table.py. The shared contract is the authority; this copy exists so that the table can be re-checked without the shared folder. Contract SHA-256: 964d87473102ee93bb66bbd84705dcd05220749ff31aea0412ffd9bf05830e45 -->

## 6. Address classification rule — table version `SUT-2025-10-09b`

**Source data:** the IANA IPv4 Special-Purpose Address Registry and the IANA IPv6 Special-Purpose Address Registry, both "Last Updated 2025-10-09", retrieved from iana.org, **with their attribute columns** (Destination, Forwardable, Globally Reachable, Reserved-by-Protocol).

An entry is **not** prohibited merely because it appears in a registry. The decision is made from its attributes, plus a short list of named product exclusions.

**The rule, in order:**

1. **Find the most specific registry entry containing the address** (longest prefix). If there is none, go to step 3.
2. **Attribute rule.** The address is **prohibited** if, for that entry, any of these holds:
   - Destination is not `True`;
   - Forwardable is not `True`;
   - Globally Reachable is not `True`;
   - Reserved-by-Protocol is not `False`.

   A registry footnote marker is ignored (`False [1]` is `False`). **A blank cell, `N/A`, or any other value counts as "not True" / "not False" — unknown means deny.**
3. **Product exclusions.** The address is **prohibited** if it falls in any range of the product-exclusion table below, whatever its attributes.
4. An address carrying a zone / scope identifier, or one that cannot be parsed, is prohibited.
5. Otherwise the address is allowed.

A platform helper ("is this address global?") MAY be used as an **additional** reason to refuse. It MUST NOT be the only check and MUST NOT allow anything rules 2–4 prohibit.

**Product exclusions** — the complete list; each has a stated reason and basis:

| # | Range | Why it is excluded | Basis |
|---|---|---|---|
| PX1 | `224.0.0.0/4` | IPv4 multicast. Not a single host; not in the special-purpose registry at all (source: IANA IPv4 Address Space Registry). | Named ("multicast") in the policy direction; in force |
| PX2 | every IPv6 address outside `2000::/3` (this includes `ff00::/8` multicast and the old site-local `fec0::/10`) | IANA has allocated global unicast space only from `2000::/3` (source: IANA IPv6 Address Space Registry). Anything else is not an ordinary public host. | Proposed in the address-classification specification; in force |
| PX3 | `64:ff9b::/96` | A translation mechanism: the address wraps an IPv4 address, which could be a prohibited one. **Its registry attributes alone would not deny it** — this is a deliberate product exclusion. | Named ("transition / mechanism ranges") in the policy direction; in force |
| PX4 | `2002::/16` (6to4), `2001::/32` (Teredo) | Transition mechanisms that wrap IPv4 addresses. Already denied by rule 2 (their "Globally Reachable" value is "N/A", not "True"); named here so the reason is on record. | as PX3 |

Loopback, private-use, link-local (which contains the common cloud metadata address `169.254.169.254`), unique-local (which contains `fd00:ec2::254`), shared address space and IPv4-mapped IPv6 need no product exclusion: rule 2 already prohibits them, as the table shows.

**The registry entries and the result of rule 2** (attributes exactly as published; footnote markers removed):

| Block | Registry name | Dest. | Fwd. | Global | Reserved | Result |
|---|---|---|---|---|---|---|
| `0.0.0.0/8` | "This network" | False | False | False | True | **deny** |
| `0.0.0.0/32` | "This host on this network" | False | False | False | True | **deny** |
| `10.0.0.0/8` | Private-Use | True | True | False | False | **deny** |
| `100.64.0.0/10` | Shared Address Space | True | True | False | False | **deny** |
| `127.0.0.0/8` | Loopback | False | False | False | True | **deny** |
| `169.254.0.0/16` | Link Local | True | False | False | True | **deny** |
| `172.16.0.0/12` | Private-Use | True | True | False | False | **deny** |
| `192.0.0.0/24` | IETF Protocol Assignments | False | False | False | False | **deny** |
| `192.0.0.0/29` | IPv4 Service Continuity Prefix | True | True | False | False | **deny** |
| `192.0.0.8/32` | IPv4 dummy address | False | False | False | False | **deny** |
| `192.0.0.9/32` | Port Control Protocol Anycast | True | True | True | False | not denied |
| `192.0.0.10/32` | Traversal Using Relays around NAT Anycast | True | True | True | False | not denied |
| `192.0.0.170/32`, `192.0.0.171/32` | NAT64/DNS64 Discovery | False | False | False | True | **deny** |
| `192.0.2.0/24` | Documentation (TEST-NET-1) | False | False | False | False | **deny** |
| `192.31.196.0/24` | AS112-v4 | True | True | True | False | not denied |
| `192.52.193.0/24` | AMT | True | True | True | False | not denied |
| `192.88.99.0/24` | Deprecated (6to4 Relay Anycast) | blank | blank | blank | blank | **deny** (unknown) |
| `192.88.99.2/32` | 6a44-relay anycast address | True | True | False | False | **deny** |
| `192.168.0.0/16` | Private-Use | True | True | False | False | **deny** |
| `192.175.48.0/24` | Direct Delegation AS112 Service | True | True | True | False | not denied |
| `198.18.0.0/15` | Benchmarking | True | True | False | False | **deny** |
| `198.51.100.0/24` | Documentation (TEST-NET-2) | False | False | False | False | **deny** |
| `203.0.113.0/24` | Documentation (TEST-NET-3) | False | False | False | False | **deny** |
| `240.0.0.0/4` | Reserved | False | False | False | True | **deny** |
| `255.255.255.255/32` | Limited Broadcast | True | False | False | True | **deny** |
| `::1/128` | Loopback Address | False | False | False | True | **deny** |
| `::/128` | Unspecified Address | False | False | False | True | **deny** |
| `::ffff:0:0/96` | IPv4-mapped Address | False | False | False | True | **deny** |
| `64:ff9b::/96` | IPv4-IPv6 Translation | True | True | True | False | **deny — product exclusion PX3** |
| `64:ff9b:1::/48` | IPv4-IPv6 Translation | True | True | False | False | **deny** |
| `100::/64` | Discard-Only Address Block | True | True | False | False | **deny** |
| `100:0:0:1::/64` | Dummy IPv6 Prefix | False | False | False | False | **deny** |
| `2001::/23` | IETF Protocol Assignments | False | False | False | False | **deny** |
| `2001::/32` | TEREDO | True | True | N/A | False | **deny** (unknown; also PX4) |
| `2001:1::1/128` | Port Control Protocol Anycast | True | True | True | False | not denied |
| `2001:1::2/128` | Traversal Using Relays around NAT Anycast | True | True | True | False | not denied |
| `2001:1::3/128` | DNS-SD Service Registration Protocol Anycast | True | True | True | False | not denied |
| `2001:2::/48` | Benchmarking | True | True | False | False | **deny** |
| `2001:3::/32` | AMT | True | True | True | False | not denied |
| `2001:4:112::/48` | AS112-v6 | True | True | True | False | not denied |
| `2001:10::/28` | Deprecated (previously ORCHID) | blank | blank | blank | blank | **deny** (unknown) |
| `2001:20::/28` | ORCHIDv2 | True | True | True | False | not denied |
| `2001:30::/28` | Drone Remote ID Protocol Entity Tags (DETs) | True | True | True | False | not denied |
| `2001:db8::/32` | Documentation | False | False | False | False | **deny** |
| `2002::/16` | 6to4 | True | True | N/A | False | **deny** (unknown; also PX4) |
| `2620:4f:8000::/48` | Direct Delegation AS112 Service | True | True | True | False | not denied |
| `3fff::/20` | Documentation | False | False | False | False | **deny** |
| `5f00::/16` | Segment Routing (SRv6) SIDs | True | True | False | False | **deny** |
| `fc00::/7` | Unique-Local | True | True | False | False | **deny** |
| `fe80::/10` | Link-Local Unicast | True | False | False | True | **deny** |

**Entries that are "not denied".** Fourteen entries have attributes describing ordinary reachable addresses (anycast service addresses, AS112, AMT, ORCHIDv2, DETs, and one translation prefix). Thirteen of them are therefore **allowed** by this contract; none is expected to host an ordinary website, and a connection to one still has to pass the TLS invariant. The fourteenth, `64:ff9b::/96`, is prohibited by PX3 (and, lying outside `2000::/3`, by PX2).

**There is no allow-list for local addresses and no "trusted host" exception in this request class.**

**Ownership and updates.**

- The shared contract owns the rule, the product-exclusion list and the table version.
- The table is **pinned**. A conforming implementation carries exactly the version it was built with, states it, and has a test vector for every registry entry, every product exclusion and every rule above.
- **The table is never fetched or refreshed at run time**, and never updated automatically.
- A refresh from IANA is a **reviewed shared-policy update**: a new table version in this file, reviewed, **approved by the maintainers before any component adopts it**, and each component's tests re-run against the new version before it ships.
- Until such an approved update, a change at IANA has no effect on any component.


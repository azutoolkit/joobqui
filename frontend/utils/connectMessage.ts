// Why a device-code connect did not complete, by the code the server or the portal gave.
const connectErrors: Record<string, string> = {
  invalid_public_url: 'Enter the https address people will open the console at, such as https://jobs.example.com. A plain http address, localhost included, is refused: use a tunnel that gives you an https address.',
  https_origin_required: 'The public address must be an https address without a path.',
  paid_license_required: 'Your organization needs an active paid self-hosted licence.',
  untrusted_license_signer: 'The licence could not be verified by this server. Update the server, then get a new code.',
  license_origin_mismatch: 'The licence was issued for another address. Check the public address and get a new code.',
  license_service_unavailable: 'The JoobQ portal could not be reached. Check this server\'s outbound network, then get a new code.',
  deployment_disabled: 'The JoobQ team disabled your organization\'s server at this address. Contact support.',
  deployment_limit_reached: 'Your organization has connected as many servers as its licence allows. Disable one on the licensing page, then get a new code.',
  too_many_pending_requests: 'Too many connect requests from this network. Wait ten minutes, then get a new code.',
  connect_unavailable: 'This build cannot connect to JoobQ.',
  data_dir_not_writable: 'Connected, but the licence could not be saved: the data directory is not writable.',
}
export const connectMessage = (code: string | null | undefined) => (code ? (connectErrors[code] ?? 'Connecting to JoobQ did not complete. Get a new code.') : null)

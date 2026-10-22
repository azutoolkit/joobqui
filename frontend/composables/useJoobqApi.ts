import { getApi } from '~/services/api/registry'

/** The installed backend driver (mock or live); only valid in the browser. */
export const useJoobqApi = () => getApi()

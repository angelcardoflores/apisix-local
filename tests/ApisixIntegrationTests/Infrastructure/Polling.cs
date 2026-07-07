namespace ApisixIntegrationTests.Infrastructure;

public static class Polling
{
    /// <summary>Reintenta 'condition' cada 'interval' hasta que devuelva true o se agote 'timeout'. Devuelve si se cumplio a tiempo.</summary>
    public static async Task<bool> WaitUntilAsync(Func<Task<bool>> condition, TimeSpan timeout, TimeSpan interval)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            if (await condition())
            {
                return true;
            }

            await Task.Delay(interval);
        }

        return await condition();
    }
}
